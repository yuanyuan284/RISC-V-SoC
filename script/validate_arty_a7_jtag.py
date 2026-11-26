"""Run reproducible OpenOCD/GDB validation on Arty A7-35T via BSCANE2 tunnel."""
import argparse
from pathlib import Path
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
OPENOCD_DEFAULT = r'D:\risc-v\toolchain\jtag\xpack-openocd-0.12.0-7\bin\openocd.exe'
GDB_DEFAULT = r'D:\risc-v\toolchain\xpack-riscv-none-elf-gcc-15.2.0-1\bin\riscv-none-elf-gdb.exe'


def start_bridge(serial_id, port, log_path):
    python = Path(sys.executable)
    flags = getattr(subprocess, 'CREATE_NO_WINDOW', 0)
    log = log_path.open('wb')
    proc = subprocess.Popen(
        [str(python), '-B', str(ROOT / 'script/arty_a7_d2xx_jtag.py'),
         '--serial', serial_id, '--port', str(port)],
        cwd=ROOT, stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT,
        creationflags=flags,
    )
    try:
        for _ in range(100):
            if 'bridge ready' in log_path.read_text(errors='replace'):
                return proc, log
            if proc.poll() is not None:
                raise RuntimeError('FTDI JTAG bridge exited early')
            time.sleep(0.1)
        raise RuntimeError('FTDI JTAG bridge startup timed out')
    except BaseException:
        if proc.poll() is None:
            proc.kill()
            proc.wait()
        log.close()
        raise


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('mode', choices=('tap', 'ram', 'gdb', 'xip-ro', 'perf'))
    parser.add_argument('--serial', default='210319B0C531A')
    parser.add_argument('--port', type=int, default=9824)
    parser.add_argument('--output-dir', type=Path, required=True)
    parser.add_argument('--openocd', default=OPENOCD_DEFAULT)
    parser.add_argument('--gdb', default=GDB_DEFAULT)
    parser.add_argument('--flash-backup', type=Path)
    args = parser.parse_args()

    out = args.output_dir.resolve()
    out.mkdir(parents=True, exist_ok=True)
    flags = getattr(subprocess, 'CREATE_NO_WINDOW', 0)
    base_cmd = [args.openocd, '-c', f'set _PORT {args.port}']
    if args.mode == 'tap':
        base_cmd += ['-c', 'set arty_tap_only 1']
    base_cmd += ['-f', str(ROOT / 'script/openocd/board-arty-a7-bscan.cfg')]

    proc, bridge_log = start_bridge(args.serial, args.port, out / f'bridge_{args.mode}.log')
    try:
        if args.mode == 'gdb':
            gdb_script = out / 'validate-arty.gdb'
            gdb_script.write_text(
                (ROOT / 'script/gdb/validate-debug.gdb').read_text(encoding='utf-8')
                .replace('monitor halt\ndetach', 'monitor resume\ndetach'),
                encoding='utf-8',
            )
            ocd_log_path = out / 'openocd_gdb.log'
            with ocd_log_path.open('wb') as ocd_log:
                server = subprocess.Popen(
                    base_cmd + ['-c', 'init'], cwd=ROOT, stdin=subprocess.DEVNULL,
                    stdout=ocd_log, stderr=subprocess.STDOUT, creationflags=flags,
                )
                try:
                    for _ in range(300):
                        if 'Listening on port 3333' in ocd_log_path.read_text(errors='replace'):
                            break
                        if server.poll() is not None:
                            raise RuntimeError('OpenOCD exited early')
                        time.sleep(0.1)
                    else:
                        raise RuntimeError('OpenOCD GDB server timed out')
                    with (out / 'gdb_validation.log').open('wb') as glog:
                        done = subprocess.run(
                            [args.gdb, '-q', '-batch', '-x', str(gdb_script),
                             str(ROOT / 'build/debug/debug_demo.elf')],
                            cwd=ROOT, stdin=subprocess.DEVNULL, stdout=glog,
                            stderr=subprocess.STDOUT, creationflags=flags, timeout=300,
                        )
                    (out / 'gdb_validation.exit').write_text(str(done.returncode), encoding='ascii')
                    if done.returncode != 0:
                        sys.exit(done.returncode)
                finally:
                    server.terminate()
                    server.wait()
            return

        if args.mode == 'tap':
            actions = 'init; scan_chain; shutdown'
        elif args.mode == 'ram':
            actions = (
                'init; halt; '
                'mww 0x80000000 0x12345678; mww 0x8000fffc 0x5599aacc; '
                'if {[lindex [read_memory 0x80000000 32 1] 0] != 0x12345678} {error {RAM start mismatch}}; '
                'if {[lindex [read_memory 0x8000fffc 32 1] 0] != 0x5599aacc} {error {RAM end mismatch}}; '
                'echo {RAM_64K_OK}; step; resume; shutdown'
            )
        elif args.mode == 'xip-ro':
            # Read-only XIP verification + hardware write-guard check (0 SPI writes!)
            actions = (
                'init; halt; '
                'set w0 [read_memory 0x30000000 32 4]; '
                'set w8 [read_memory 0x30800000 32 4]; '
                'set we [read_memory 0x30e00000 32 4]; '
                'echo "FLASH_000000 $w0"; '
                'echo "FLASH_800000 $w8"; '
                'echo "FLASH_E00000 $we"; '
                'set rc [read_memory 0x40003000 32 1]; '
                'echo "FLASH_READ_COUNT $rc"; '
                'set st0 [read_memory 0x4000400c 32 1]; '
                'echo "WRITER_INIT_STATUS $st0"; '
                'mww 0x40004000 0x00df0000; mww 0x40004008 1; '
                'set st1 [read_memory 0x4000400c 32 1]; '
                'echo "WRITER_LOW_GUARD $st1"; '
                'mww 0x4000400c 4; '
                'mww 0x40004000 0x00e40000; mww 0x40004008 1; '
                'set st2 [read_memory 0x4000400c 32 1]; '
                'echo "WRITER_HIGH_GUARD $st2"; '
                'mww 0x4000400c 4; '
                'resume; shutdown'
            )
        elif args.mode == 'perf':
            # Verify 2 hardware triggers and live mcycle CSR on 50 MHz Arty CPU
            actions = (
                'init; halt; '
                'set c1 [lindex [reg mcycle] 2]; '
                'resume; after 50; halt; '
                'set c2 [lindex [reg mcycle] 2]; '
                'echo "MCYCLE_BEFORE $c1"; '
                'echo "MCYCLE_AFTER $c2"; '
                'bp 0x80000000 4 hw; bp 0x80000004 4 hw; '
                'echo {TWO_HW_BP_OK}; '
                'rbp 0x80000000; rbp 0x80000004; '
                'resume; shutdown'
            )

        with (out / f'openocd_{args.mode}.log').open('wb') as ocd_log:
            done = subprocess.run(
                base_cmd + ['-c', actions], cwd=ROOT, stdin=subprocess.DEVNULL,
                stdout=ocd_log, stderr=subprocess.STDOUT, creationflags=flags, timeout=180,
            )
        (out / f'openocd_{args.mode}.exit').write_text(str(done.returncode), encoding='ascii')
        if done.returncode != 0:
            sys.exit(done.returncode)
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait()
        bridge_log.close()


if __name__ == '__main__':
    main()
