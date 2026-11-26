"""Capture a read-only Arty probe stream twice and compare both 16 MiB images."""
import argparse
import hashlib
from pathlib import Path
import subprocess
import sys
from time import monotonic

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'build/deps/pyserial'))

SIZE = 16 * 1024 * 1024
CHUNK = 2048
METADATA = 129  # six JEDEC bytes and 123 SFDP bytes


def capture(args, directory):
    import serial

    directory.mkdir()
    bitstream = args.bitstream.resolve(strict=True)
    script = ROOT / 'script/program_arty_a7_sram.ps1'
    command = ['powershell.exe', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
               '-File', str(script), '-Bitstream', str(bitstream), '-Serial', args.serial,
               '-LogDir', str(directory)]
    port = serial.Serial(baudrate=2_000_000, timeout=1)
    port.dtr = port.rts = False
    port.port = args.port
    port.open()
    if hasattr(port, 'set_buffer_size'):
        port.set_buffer_size(rx_size=4 * 1024 * 1024, tx_size=65536)
    with port, (directory / 'program_console.log').open('wb') as log:
        port.reset_input_buffer()
        program = subprocess.Popen(command, cwd=ROOT, stdin=subprocess.DEVNULL, stdout=log,
                                   stderr=subprocess.STDOUT)
        try:
            deadline = monotonic() + 300
            metadata = bytearray()
            while len(metadata) < METADATA and monotonic() < deadline:
                if program.poll() not in (None, 0):
                    raise RuntimeError('Vivado SRAM configuration failed')
                metadata.extend(port.read(METADATA - len(metadata)))
            (directory / 'metadata.bin').write_bytes(metadata)
            if len(metadata) != METADATA or metadata[:3] != bytes.fromhex(args.jedec):
                raise RuntimeError(f'Invalid probe metadata: {metadata[:16].hex()}')
            print(f'{directory.name} JEDEC {metadata[:6].hex()} SFDP {metadata[6:10].hex()}', flush=True)
            digest = hashlib.sha256()
            with (directory / 'flash.partial').open('xb') as image:
                for count in range(0, SIZE, CHUNK):
                    port.write(b'G')
                    chunk = bytearray()
                    deadline = monotonic() + 5
                    while len(chunk) < CHUNK and monotonic() < deadline:
                        chunk.extend(port.read(CHUNK - len(chunk)))
                    image.write(chunk)
                    if len(chunk) != CHUNK:
                        raise RuntimeError(f'Short read at flash byte {count + len(chunk)}')
                    digest.update(chunk)
                    if (count + CHUNK) % (1024 * 1024) == 0:
                        print(f'{directory.name} {count + CHUNK}/{SIZE}', flush=True)
            if program.wait(timeout=20) != 0:
                raise RuntimeError('Vivado SRAM configuration failed')
            return bytes(metadata), digest.hexdigest()
        finally:
            if program.poll() is None:
                program.kill()
                program.wait()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('bitstream', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--port', default='COM5')
    parser.add_argument('--serial', required=True)
    parser.add_argument('--jedec', required=True, help='expected three-byte ID from a first probe')
    args = parser.parse_args()
    if len(bytes.fromhex(args.jedec)) != 3:
        parser.error('--jedec must contain exactly three hex bytes')
    output = args.output.resolve()
    output.mkdir(parents=True)
    first, second = output / 'read1', output / 'read2'
    metadata, digest = capture(args, first)
    if capture(args, second) != (metadata, digest):
        raise RuntimeError('The two Flash reads disagree')
    first_image, second_image = first / 'flash.partial', second / 'flash.partial'
    with first_image.open('rb') as a, second_image.open('rb') as b:
        for _ in range(SIZE // 65536):
            if a.read(65536) != b.read(65536):
                raise RuntimeError('Byte comparison of Flash images failed')
    first_image.rename(output / 'flash.bin')
    print(f'Double read complete. {SIZE} bytes, SHA256 {digest}', flush=True)


if __name__ == '__main__':
    main()
