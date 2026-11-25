"""Host tests for Arty A7-35T FreeRTOS Vivado build preparation and constraints."""
from pathlib import Path
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'script'))

import prepare_arty_a7_rtos as arty_rtos


class ArtyA7RtosBuildTests(unittest.TestCase):
    def test_prepare_arty_a7_rtos_does_not_depend_on_td_script(self):
        text = (ROOT / 'script/prepare_arty_a7_rtos.py').read_text(encoding='utf-8')
        self.assertNotIn('prepare_td_project', text)
        self.assertIn('prepare_uart_rtl', text)
        self.assertIn('prepare_sync_reset_cpu', text)

    def test_arty_rtos_tcl_includes_rtos_peripherals_and_timing_gates(self):
        tcl = (ROOT / 'script/arty_a7_rtos.tcl').read_text(encoding='utf-8')
        self.assertIn('set top arty_a7_stage3_rtos_top', tcl)
        for name in (
            'arty_a7_stage3_rtos_top.v',
            'stage3_rtos_top.v',
            'rtos_clint.v',
            'rtos_plic.v',
            'rtos_event.v',
            'stage3_clock.v',
            'stage3_memory.v',
        ):
            self.assertIn(name, tcl)
        self.assertIn('arty_a7_stage3_uart.xdc', tcl)
        self.assertIn('soc/pll/mmcm/CLKOUT0', tcl)
        self.assertIn('arty_a7_stage3_rtos.bit', tcl)

    def test_arty_rtos_top_wraps_stage3_rtos_top_with_status_leds(self):
        rtl = (ROOT / 'rtl/arty_a7/arty_a7_stage3_rtos_top.v').read_text(encoding='utf-8')
        self.assertIn('module arty_a7_stage3_rtos_top', rtl)
        self.assertIn('stage3_rtos_top soc(', rtl)
        self.assertIn('output wire [3:0] led', rtl)

    def test_write_rtos_sim_words_pads_to_64k_and_rejects_oversize(self):
        with tempfile.TemporaryDirectory() as tmp:
            bin_path = Path(tmp) / 'freertos.bin'
            words_path = Path(tmp) / 'freertos.words'
            bin_path.write_bytes(b'\x78\x56\x34\x12\xef\xcd\xab\x90')
            arty_rtos.write_rtos_sim_words(bin_path, words_path)
            lines = words_path.read_text(encoding='ascii').splitlines()
            self.assertEqual(len(lines), 16384)
            self.assertEqual(lines[0], '12345678')
            self.assertEqual(lines[1], '90abcdef')
            self.assertEqual(lines[-1], '00000000')

            oversize = Path(tmp) / 'too_big.bin'
            oversize.write_bytes(b'\x00' * 61441)
            with self.assertRaises(ValueError):
                arty_rtos.write_rtos_sim_words(oversize, words_path)


if __name__ == '__main__':
    unittest.main()
