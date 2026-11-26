"""Format the selected BootROM and shared UART RTL in the build directory."""
from pathlib import Path

from prepare_stage3_images import words
from prepare_uart_rtl import prepare_uart

if __name__ == '__main__':
    directory = Path.cwd()
    bootrom = (directory / 'bootrom.bin').read_bytes()
    if not 0 < len(bootrom) <= 8192:
        raise ValueError('BootROM must fit in 8 KiB')
    (directory / 'bootrom.words.hex').write_text(words(bootrom.ljust(8192, b'\0')), encoding='ascii')
    prepare_uart(directory)
