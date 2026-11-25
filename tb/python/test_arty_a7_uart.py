"""Host tests for Arty A7-35T Vivado build preparation and constraints."""
from pathlib import Path
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'script'))

import prepare_uart_rtl as uart_rtl
from test_uart_upload import FakeSerial
from uart_upload import transfer
from uart_upload_stage3 import BANNER, packet


class ArtyA7UartBuildTests(unittest.TestCase):
    def test_prepare_arty_a7_does_not_depend_on_td_script(self):
        text = (ROOT / 'script/prepare_arty_a7_uart.py').read_text(encoding='utf-8')
        self.assertNotIn('prepare_td_project', text)
        self.assertIn('prepare_uart_rtl', text)

    def test_sync_reset_cpu_converts_exact_async_blocks_without_modifying_source(self):
        sample = (
            'module VexRiscv(input clk, input reset);\n'
            '  always @ (posedge clk or posedge reset) begin\n'
            '    if (reset) a <= 0;\n'
            '  end\n'
            '  always @(posedge clk or posedge reset) begin\n'
            '    if (reset) b <= 0;\n'
            '  end\n'
            'endmodule\n'
        )
        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp) / 'VexRiscv.v'
            dst = Path(tmp) / 'VexRiscv_arty_sync.v'
            src.write_text(sample, encoding='ascii')
            uart_rtl.prepare_sync_reset_cpu(src, dst, expected_blocks=2)
            self.assertEqual(src.read_text(encoding='ascii'), sample)
            converted = dst.read_text(encoding='ascii')
            self.assertNotIn('or posedge reset', converted)
            self.assertEqual(converted.count('always @(posedge clk) begin'), 2)

            with self.assertRaises(ValueError):
                uart_rtl.prepare_sync_reset_cpu(src, dst, expected_blocks=3)

    def test_arty_xdc_sets_configuration_voltage_properties(self):
        xdc = (ROOT / 'constraints/arty_a7_stage3_uart.xdc').read_text(encoding='utf-8')
        self.assertIn('set_property CFGBVS VCCO [current_design]', xdc)
        self.assertIn('set_property CONFIG_VOLTAGE 3.3 [current_design]', xdc)
        for pin, port in (('H5', 'led[0]'), ('J5', 'led[1]'), ('T9', 'led[2]'), ('T10', 'led[3]')):
            self.assertIn(f'PACKAGE_PIN {pin}', xdc)
            self.assertIn(port, xdc)

    def test_arty_tcl_uses_led_wrapper_top(self):
        tcl = (ROOT / 'script/arty_a7_uart.tcl').read_text(encoding='utf-8')
        self.assertIn('set top arty_a7_stage3_uart_top', tcl)
        self.assertIn('arty_a7_stage3_uart_top.v', tcl)
        self.assertIn('soc/pll/mmcm/CLKOUT0', tcl)

    def test_program_sram_tcl_matches_digilent_channel_suffix_and_checks_done(self):
        tcl = (ROOT / 'script/program_arty_a7_sram.tcl').read_text(encoding='utf-8')
        self.assertIn('*/Digilent/${serial_prefix}*', tcl)
        self.assertIn('xc7a35t', tcl)
        self.assertIn('REGISTER.IR.BIT5_DONE', tcl)
        self.assertNotIn('program_hw_cfgmem', tcl)

    def test_chunked_transfer_verifies_every_ack_and_rejects_invalid_chunk_size(self):
        frame = packet(bytes(range(140)))
        replies = b'A' * 16 + b'H' + b'A' * (len(frame) - 16) + b'G'
        progress = []
        serial = FakeSerial(replies, banner=BANNER, output=b'STAGE3 PASS')
        transfer(serial, frame, b'STAGE3 PASS', banner=BANNER,
                 progress=lambda done, total: progress.append((done, total)),
                 chunk_size=64)
        self.assertEqual(bytes(serial.sent), frame)
        self.assertEqual(progress[-1], (140, 140))

        with self.assertRaises(ValueError):
            transfer(FakeSerial(replies, banner=BANNER), frame, banner=BANNER, chunk_size=0)
        with self.assertRaises(ValueError):
            transfer(FakeSerial(replies, banner=BANNER), frame, banner=BANNER, chunk_size=65)
        bad_replies = b'A' * 16 + b'H' + b'A' * 63 + b'E' + b'A' * 76 + b'G'
        with self.assertRaises(RuntimeError):
            transfer(FakeSerial(bad_replies, banner=BANNER), frame, banner=BANNER, chunk_size=64)


if __name__ == '__main__':
    unittest.main()
