"""Prepare Stage 3 FreeRTOS RTL, synchronous-reset CPU, and firmware for Arty A7."""
import argparse
from pathlib import Path
import struct

from prepare_stage3_images import OUT, words
from prepare_uart_rtl import ROOT, prepare_sync_reset_cpu, prepare_uart


def write_rtos_sim_words(binary_path, destination):
    """Expand a BootROM-compatible FreeRTOS BIN into a 64 KiB 32-bit hex word image."""
    binary = Path(binary_path).read_bytes()
    if not 0 < len(binary) <= 61440:
        raise ValueError('FreeRTOS BIN exceeds the 60 KiB BootROM application region')
    padded = binary + bytes(65536 - len(binary))
    Path(destination).write_text(
        ''.join(f'{word:08x}\n' for (word,) in struct.iter_unpack('<I', padded)),
        encoding='ascii',
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path)
    parser.add_argument('--cpu', type=Path, required=True,
                        help='VexRiscvRtos.v source to convert to synchronous reset')
    parser.add_argument('--firmware', type=Path, default=ROOT / 'build/rtos/freertos.bin',
                        help='FreeRTOS BIN image for --simulate')
    parser.add_argument('--simulate', action='store_true')
    args = parser.parse_args()

    bootrom = OUT / 'bootrom.bin'
    if not bootrom.is_file():
        parser.error('Run script/build_stage3_firmware.ps1 first')
    image = bootrom.read_bytes()
    if not 0 < len(image) <= 8192:
        parser.error('Stage 3 BootROM must fit in 8 KiB')
    if not args.cpu.is_file():
        parser.error(f'RTOS CPU source not found: {args.cpu}')

    args.output.mkdir(parents=True, exist_ok=True)
    (args.output / 'bootrom.words.hex').write_text(words(image.ljust(8192, b'\0')), encoding='ascii')
    prepare_uart(args.output)
    prepare_sync_reset_cpu(args.cpu, args.output / 'VexRiscvRtos_arty_sync.v')

    if args.simulate:
        if not args.firmware.is_file():
            parser.error(f'Run script/build_rtos_firmware.ps1 first; missing {args.firmware}')
        write_rtos_sim_words(args.firmware, args.output / 'freertos.words')


if __name__ == '__main__':
    main()
