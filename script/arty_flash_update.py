"""Host driver for the RAM-resident Arty A7-35T UART Flash updater (M2.2).

Write/erase operations are strictly confined to the authorized blank user
window [0xE00000, 0xE40000) (double-guarded in both host script and RTL).
"""
import argparse
import hashlib
from pathlib import Path
import struct
import subprocess
import sys
import time
import zlib

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'build/deps/pyserial'))
sys.path.insert(0, str(ROOT / 'script'))

from validate_arty_a7_jtag import GDB_DEFAULT, OPENOCD_DEFAULT, start_bridge

USER_START = 0xE00000
USER_END = 0xE40000
SECTOR_SIZE = 0x10000
PAYLOAD_MAX = 45056


def check_write_range(addr, length):
    if addr < USER_START or length <= 0 or addr + length > USER_END:
        raise ValueError(
            f'Refusing write/erase outside authorized user window '
            f'[0x{USER_START:06x}, 0x{USER_END:06x}): '
            f'0x{addr:06x}..0x{addr + length:06x}'
        )


def open_port(port_name, timeout=10.0):
    import serial
    port = serial.Serial(port=None, baudrate=115200, timeout=timeout, write_timeout=5)
    port.dtr = False
    port.rts = False
    port.port = port_name
    port.open()
    return port


def read_exact(port, count, deadline_s=30.0):
    buf = bytearray()
    end = time.monotonic() + deadline_s
    while len(buf) < count and time.monotonic() < end:
        chunk = port.read(count - len(buf))
        if chunk:
            buf.extend(chunk)
    if len(buf) != count:
        raise RuntimeError(f'Short UART read: got {len(buf)}/{count} bytes ({bytes(buf[:32])!r})')
    return bytes(buf)


def load_updater_via_jtag(elf_path, port_name, serial_id, jtag_port, out_dir):
    out = Path(out_dir).resolve()
    out.mkdir(parents=True, exist_ok=True)
    flags = getattr(subprocess, 'CREATE_NO_WINDOW', 0)
    base_cmd = [
        OPENOCD_DEFAULT, '-c', f'set _PORT {jtag_port}',
        '-f', str(ROOT / 'script/openocd/board-arty-a7-bscan.cfg'), '-c', 'init',
    ]
    gdb_script = out / 'load_updater.gdb'
    gdb_script.write_text(
        'set pagination off\n'
        'set confirm off\n'
        'target extended-remote 127.0.0.1:3333\n'
        'monitor halt\n'
        'set $mstatus = 0\n'
        'set $mie = 0\n'
        'load\n'
        'compare-sections\n'
        'monitor resume\n'
        'detach\n'
        'quit\n',
        encoding='utf-8',
    )
    with open_port(port_name, timeout=2.0) as com:
        com.reset_input_buffer()
        proc, bridge_log = start_bridge(serial_id, jtag_port, out / 'bridge_updater.log')
        try:
            ocd_log_path = out / 'openocd_updater.log'
            with ocd_log_path.open('wb') as ocd_log:
                server = subprocess.Popen(
                    base_cmd, cwd=ROOT, stdin=subprocess.DEVNULL,
                    stdout=ocd_log, stderr=subprocess.STDOUT, creationflags=flags,
                )
                try:
                    for _ in range(300):
                        if 'Listening on port 3333' in ocd_log_path.read_text(errors='replace'):
                            break
                        if server.poll() is not None:
                            raise RuntimeError('OpenOCD exited early while loading updater')
                        time.sleep(0.1)
                    else:
                        raise RuntimeError('OpenOCD GDB server timed out')
                    with (out / 'gdb_updater.log').open('wb') as glog:
                        done = subprocess.run(
                            [GDB_DEFAULT, '-q', '-batch', '-x', str(gdb_script), str(elf_path)],
                            cwd=ROOT, stdin=subprocess.DEVNULL, stdout=glog,
                            stderr=subprocess.STDOUT, creationflags=flags, timeout=120,
                        )
                    if done.returncode != 0:
                        raise RuntimeError(f'GDB load updater failed with rc={done.returncode}')
                finally:
                    server.terminate()
                    server.wait()
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()
            bridge_log.close()

        deadline = time.monotonic() + 10.0
        seen = bytearray()
        while time.monotonic() < deadline:
            data = com.read(com.in_waiting or 1)
            if data:
                seen.extend(data)
                if b'UPDATER READY\r\n' in seen:
                    print('UPDATER READY (loaded via BSCANE2 JTAG)', flush=True)
                    return
        raise RuntimeError(f'Did not observe UPDATER READY banner; saw {bytes(seen)!r}')


def cmd_ping(port):
    port.reset_input_buffer()
    port.write(b'Q')
    resp = read_exact(port, 2, 5.0)
    if resp != b'OK':
        raise RuntimeError(f'Unexpected ping response: {resp!r}')
    print('PING OK', flush=True)


def cmd_erase(port, addr):
    if addr % SECTOR_SIZE != 0:
        raise ValueError(f'Erase address must be 64 KiB aligned: 0x{addr:06x}')
    check_write_range(addr, SECTOR_SIZE)
    port.write(b'E' + struct.pack('<I', addr))
    status = read_exact(port, 1, 15.0)
    if status != b'O':
        code = read_exact(port, 1, 2.0)[0] if status == b'F' else -1
        raise RuntimeError(f'Erase 0x{addr:06x} failed: status={status!r} code={code}')
    print(f'ERASE_OK 0x{addr:06x}..0x{addr + SECTOR_SIZE - 1:06x}', flush=True)


def cmd_program(port, addr, data):
    if len(data) == 0 or len(data) > PAYLOAD_MAX:
        raise ValueError(f'Invalid program length: {len(data)}')
    check_write_range(addr, len(data))
    expected_crc = zlib.crc32(data) & 0xffffffff
    port.write(b'P' + struct.pack('<III', addr, len(data), expected_crc))
    hdr = read_exact(port, 1, 5.0)
    if hdr != b'H':
        code = read_exact(port, 1, 2.0)[0] if hdr == b'F' else -1
        raise RuntimeError(f'Program header rejected: {hdr!r} code={code}')
    for pos in range(0, len(data), 8):
        chunk = data[pos:pos + 8]
        port.write(chunk)
        ack = read_exact(port, 1, 5.0)
        if ack != b'A':
            raise RuntimeError(f'Expected ACK at offset {pos}, got {ack!r}')
    status = read_exact(port, 1, 60.0)
    if status != b'O':
        code = read_exact(port, 1, 2.0)[0] if status == b'F' else -1
        raise RuntimeError(f'Program 0x{addr:06x} failed: status={status!r} code={code}')
    readback_crc = struct.unpack('<I', read_exact(port, 4, 5.0))[0]
    if readback_crc != expected_crc:
        raise RuntimeError(f'Readback CRC mismatch: 0x{readback_crc:08x} != 0x{expected_crc:08x}')
    print(
        f'PROGRAM_OK 0x{addr:06x} len={len(data)} crc32=0x{readback_crc:08x} '
        f'sha256={hashlib.sha256(data).hexdigest()}',
        flush=True,
    )


def cmd_crc(port, addr, length):
    port.write(b'C' + struct.pack('<II', addr, length))
    status = read_exact(port, 1, 120.0)
    if status != b'O':
        code = read_exact(port, 1, 2.0)[0] if status == b'F' else -1
        raise RuntimeError(f'CRC 0x{addr:06x} len={length} failed: {status!r} code={code}')
    crc = struct.unpack('<I', read_exact(port, 4, 5.0))[0]
    print(f'CRC_OK 0x{addr:06x} len=0x{length:x} crc32=0x{crc:08x}', flush=True)
    return crc


def cmd_read(port, addr, length, out_path):
    port.write(b'R' + struct.pack('<II', addr, length))
    status = read_exact(port, 1, 5.0)
    if status != b'O':
        code = read_exact(port, 1, 2.0)[0] if status == b'F' else -1
        raise RuntimeError(f'Read 0x{addr:06x} failed: {status!r} code={code}')
    buf = bytearray()
    for pos in range(0, length, 256):
        chunk_len = min(256, length - pos)
        port.write(b'G')
        buf.extend(read_exact(port, chunk_len, 10.0))
    data = bytes(buf)
    Path(out_path).write_bytes(data)
    print(
        f'READ_OK 0x{addr:06x} len={length} crc32=0x{zlib.crc32(data) & 0xffffffff:08x} '
        f'sha256={hashlib.sha256(data).hexdigest()} -> {out_path}',
        flush=True,
    )
    return data


def parse_int(text):
    return int(text, 0)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--port', default='COM5')
    sub = parser.add_subparsers(dest='cmd', required=True)

    p_load = sub.add_parser('load-jtag')
    p_load.add_argument('--elf', type=Path, required=True)
    p_load.add_argument('--serial', default='210319B0C531A')
    p_load.add_argument('--jtag-port', type=int, default=9824)
    p_load.add_argument('--output-dir', type=Path, required=True)

    sub.add_parser('ping')

    p_erase = sub.add_parser('erase')
    p_erase.add_argument('--addr', type=parse_int, required=True)

    p_prog = sub.add_parser('program')
    p_prog.add_argument('--addr', type=parse_int, required=True)
    src = p_prog.add_mutually_exclusive_group(required=True)
    src.add_argument('--file', type=Path)
    src.add_argument('--hex', dest='hex_bytes')

    p_crc = sub.add_parser('crc')
    p_crc.add_argument('--addr', type=parse_int, required=True)
    p_crc.add_argument('--length', type=parse_int, required=True)

    p_read = sub.add_parser('read')
    p_read.add_argument('--addr', type=parse_int, required=True)
    p_read.add_argument('--length', type=parse_int, required=True)
    p_read.add_argument('--out', type=Path, required=True)

    args = parser.parse_args()
    if args.cmd == 'load-jtag':
        load_updater_via_jtag(args.elf, args.port, args.serial, args.jtag_port, args.output_dir)
        return
    with open_port(args.port) as port:
        if args.cmd == 'ping':
            cmd_ping(port)
        elif args.cmd == 'erase':
            cmd_erase(port, args.addr)
        elif args.cmd == 'program':
            data = args.file.read_bytes() if args.file else bytes.fromhex(args.hex_bytes)
            cmd_program(port, args.addr, data)
        elif args.cmd == 'crc':
            cmd_crc(port, args.addr, args.length)
        elif args.cmd == 'read':
            cmd_read(port, args.addr, args.length, args.out)


if __name__ == '__main__':
    main()
