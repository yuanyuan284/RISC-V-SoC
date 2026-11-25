"""Prepare the shared Stage 3 UART RTL and firmware for the Arty A7 build."""
import argparse
from pathlib import Path
from shutil import copyfile

from prepare_stage3_images import OUT, words
from prepare_stage3_test_frames import ROOT, build_cases
from prepare_uart_rtl import prepare_sync_reset_cpu, prepare_uart

OPTIONAL_SIM_FILES = (
    'app_a.frame.hex',
    'app_b.frame.hex',
    'app_a.length.vh',
    'app_b.length.vh',
)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path)
    parser.add_argument('--cpu', type=Path, help='VexRiscv.v source to convert to synchronous reset')
    parser.add_argument('--simulate', action='store_true')
    args = parser.parse_args()

    bootrom = OUT / 'bootrom.bin'
    if not bootrom.is_file():
        parser.error('Run script/build_stage3_firmware.ps1 first')
    image = bootrom.read_bytes()
    if not 0 < len(image) <= 8192:
        parser.error('Stage 3 BootROM must fit in 8 KiB')

    args.output.mkdir(parents=True, exist_ok=True)
    (args.output / 'bootrom.words.hex').write_text(words(image.ljust(8192, b'\0')), encoding='ascii')
    prepare_uart(args.output)
    if args.cpu is not None:
        if not args.cpu.is_file():
            parser.error(f'CPU source not found: {args.cpu}')
        prepare_sync_reset_cpu(args.cpu, args.output / 'VexRiscv_arty_sync.v')

    if args.simulate:
        app = ROOT / 'build/stage2/app_a.bin'
        if not app.is_file():
            parser.error('Run script/build_stage2_firmware.ps1 for the UART smoke image')
        cases = build_cases(app.read_bytes())
        if len(cases['smoke']) != 160:
            parser.error('The existing UART testbench expects a 160-byte smoke frame')
        for name, frame in cases.items():
            (args.output / f'{name}.frame.hex').write_text(
                ''.join(f'{byte:02x}\n' for byte in frame), encoding='ascii')
        for name in OPTIONAL_SIM_FILES:
            source = OUT / name
            if source.is_file():
                copyfile(source, args.output / name)


if __name__ == '__main__':
    main()
