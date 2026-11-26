"""Bridge OpenOCD remote_bitbang to the Arty's Windows FTDI channel A."""
import argparse
import ctypes as ct
from ctypes import wintypes
import socket


class FtdiJtag:
    def __init__(self, serial):
        self.dll = ct.WinDLL('ftd2xx.dll')
        self.handle = wintypes.HANDLE()
        self.call('OpenEx', ct.c_char_p(serial.encode('ascii')), 1, ct.byref(self.handle))
        try:
            self.call('SetTimeouts', self.handle, 2000, 2000)
            self.call('SetLatencyTimer', self.handle, ct.c_ubyte(2))
            self.call('SetBitMode', self.handle, ct.c_ubyte(0), ct.c_ubyte(0))
            self.call('Purge', self.handle, 3)
            self.call('SetBitMode', self.handle, ct.c_ubyte(0), ct.c_ubyte(2))
            self.exchange(b'\x8a\x97\x8d\x80\x88\x8b', 0)
        except BaseException:
            self.close()
            raise

    def call(self, operation, *args):
        status = getattr(self.dll, 'FT_' + operation)(*args)
        if status:
            raise OSError(f'FT_{operation}: status {status}')

    def exchange(self, commands, reads):
        count = wintypes.DWORD()
        if commands:
            commands = bytes(commands) + (b'\x87' if reads else b'')
            self.call('Write', self.handle, ct.c_char_p(commands), len(commands), ct.byref(count))
            if count.value != len(commands):
                raise OSError('Short MPSSE write')
        if not reads:
            return b''
        data = ct.create_string_buffer(reads)
        self.call('Read', self.handle, data, reads, ct.byref(count))
        if count.value != reads:
            raise OSError('Short MPSSE read')
        return bytes(ord('1') if value & 4 else ord('0') for value in data.raw)

    def close(self):
        try:
            self.call('SetBitMode', self.handle, ct.c_ubyte(0), ct.c_ubyte(0))
        finally:
            self.call('Close', self.handle)


def serve(connection, jtag):
    pins = [bytes((0x80, 0x80 | ((value & 4) >> 2) |
                   ((value & 2) << 2) | ((value & 1) << 1), 0x8b)) for value in range(8)]
    while packet := connection.recv(4096):
        commands = bytearray()
        reads = 0
        quit_requested = False
        for code in packet:
            if ord('0') <= code <= ord('7'):
                commands.extend(pins[code - ord('0')])
            elif code == ord('R'):
                commands.append(0x81)
                reads += 1
            elif code == ord('Q'):
                quit_requested = True
                break
            elif code not in b'Bbqrst':
                raise ValueError(f'Unexpected remote_bitbang command {code:#04x}')
        result = jtag.exchange(commands, reads)
        if result:
            connection.sendall(result)
        if quit_requested:
            break


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--serial', required=True, help='exact FTDI channel A serial')
    parser.add_argument('--port', type=int, default=9824)
    options = parser.parse_args()
    if not options.serial.endswith('A'):
        parser.error('Use the channel A serial to leave the UART channel available')
    jtag = FtdiJtag(options.serial)
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as server:
            server.bind(('127.0.0.1', options.port))
            server.listen(1)
            print(f'JTAG bridge ready on 127.0.0.1:{options.port}', flush=True)
            client, _ = server.accept()
            with client:
                client.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                serve(client, jtag)
    finally:
        jtag.close()


if __name__ == '__main__':
    main()
