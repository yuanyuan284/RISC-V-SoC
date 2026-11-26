"""Host tests for Arty A7-35T unified/JTAG/XIP/dual-slot/50 MHz build invariants."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]


class ArtyA7UnifiedTests(unittest.TestCase):
    def test_slot_addresses_match_across_rtl_firmware_and_scripts(self):
        top = (ROOT / 'rtl/arty_a7/arty_a7_unified_top.v').read_text(encoding='utf-8')
        slots = (ROOT / 'fw/flash/arty_slots.h').read_text(encoding='utf-8')
        planner = (ROOT / 'script/plan_arty_slot_update.py').read_text(encoding='utf-8')
        build_fw = (ROOT / 'script/build_unified_firmware.ps1').read_text(encoding='utf-8')
        build_soc = (ROOT / 'script/build_arty_a7_unified.ps1').read_text(encoding='utf-8')

        self.assertIn('.FLASH_USER_START(24\'he00000)', top)
        self.assertIn('.FLASH_USER_END(25\'h0e40000)', top)
        self.assertIn('.FLASH_ERASE_SHIFT(16)', top)
        self.assertIn('.FLASH_ERASE_OPCODE(8\'hd8)', top)
        for token in ('0x30e00000u', '0x30e10000u', '0x30e20000u', '0x30e30000u'):
            self.assertIn(token, slots)
        self.assertIn('SLOTS = (0xe00000, 0xe10000)', planner)
        self.assertIn('RECORDS = (0xe20000, 0xe30000)', planner)
        self.assertIn('SECTOR_SIZE = 0x10000', planner)
        self.assertIn('0x30e00010', build_fw)
        self.assertIn('0x30e10010', build_fw)
        self.assertIn('0x30e00000u', build_soc)
        self.assertNotIn('0x50000', top)

    def test_flash_writer_drives_erase_opcode_msb_and_checks_user_end(self):
        writer = (ROOT / 'rtl/stage3/stage3_flash_writer.v').read_text(encoding='utf-8')
        self.assertIn('ERASE_OPCODE[7]', writer)
        self.assertIn('USER_END', writer)
        self.assertIn('{1\'b0, spi_address} < USER_END', writer)

    def test_openocd_bscan_tunnel_uses_simple_register_mode(self):
        cfg = (ROOT / 'script/openocd/board-arty-a7-bscan.cfg').read_text(encoding='utf-8')
        self.assertIn('riscv use_bscan_tunnel 6 1', cfg)
        self.assertIn('0x0362d093', cfg)
        self.assertIn('remote_bitbang', cfg)

    def test_arty_unified_tcl_checks_clock_and_timing(self):
        tcl = (ROOT / 'script/arty_a7_unified.tcl').read_text(encoding='utf-8')
        self.assertIn('ARTY_A7_TUNNEL', tcl)
        self.assertIn('FLASH_WRITE_ENABLE', tcl)
        self.assertIn('arty_a7_qspi.xdc', tcl)
        self.assertIn('debug_scan', tcl)
        self.assertIn('pll/mmcm/CLKOUT0', tcl)

    def test_arty_flash_probe_is_read_only_and_paced(self):
        probe = (ROOT / 'rtl/arty_a7/arty_a7_flash_probe.v').read_text(encoding='utf-8')
        self.assertIn('8\'h9f', probe)
        self.assertIn('8\'h5a', probe)
        self.assertIn('8\'h03', probe)
        for dangerous in ('8\'h06', '8\'h02', '8\'h20', '8\'hd8', '8\'hc7', '8\'h60'):
            self.assertNotIn(dangerous, probe)
        self.assertIn('chunk_rem', probe)

    def test_arty_flash_updater_enforces_user_window_and_safe_ram_origin(self):
        import sys
        sys.path.insert(0, str(ROOT / 'script'))
        import arty_flash_update as upd

        upd.check_write_range(0xe00000, 0x10000)
        upd.check_write_range(0xe30000, 16)
        for bad_addr, bad_len in ((0x000000, 16), (0xdf0000, 0x10000), (0xe3fff0, 32), (0xe40000, 16)):
            with self.assertRaises(ValueError):
                upd.check_write_range(bad_addr, bad_len)
        ld = (ROOT / 'fw/flash/arty_updater.ld').read_text(encoding='utf-8')
        self.assertIn('0x8000B000', ld)


if __name__ == '__main__':
    unittest.main()
