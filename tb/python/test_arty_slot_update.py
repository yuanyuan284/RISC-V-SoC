import struct
import unittest
import zlib

from plan_arty_slot_update import (
    FLASH_SIZE, RECORDS, SECTOR_SIZE, SLOTS, boot_selection, encode_record, plan,
)


def image(slot, payload):
    return struct.pack('<4sIII', b'XIP1', len(payload), 0x30000010 + SLOTS[slot],
                       zlib.crc32(payload)) + payload


class ArtySlotUpdateTests(unittest.TestCase):
    def setUp(self):
        self.flash = bytearray(b'\xff') * FLASH_SIZE
        self.a = image(0, b'a' * 64)
        self.b = image(1, b'b' * 64)
        self.flash[SLOTS[0]:SLOTS[0] + len(self.a)] = self.a

    def install_with_power_cuts(self, new_image, before, after):
        steps = plan(self.flash, new_image)
        self.assertEqual(steps['active_slot'], before)
        self.assertEqual(steps['target_slot'], after)
        payload = steps['payload_sector'][0]
        record = steps['record_sector'][0]
        for address, data in ((payload, new_image), (record, bytes.fromhex(steps['record_hex']))):
            self.flash[address:address + SECTOR_SIZE] = b'\xff' * SECTOR_SIZE
            self.assertEqual(boot_selection(self.flash)[0], before)
            for offset, value in enumerate(data):
                self.flash[address + offset] = value
                if address == payload or offset < len(data) - 1:
                    self.assertEqual(boot_selection(self.flash)[0], before)
        self.assertEqual(boot_selection(self.flash)[0], after)

    def test_two_directions_and_interrupted_erase_program_and_commit(self):
        self.install_with_power_cuts(self.b, 0, 1)
        self.install_with_power_cuts(image(0, b'c' * 64), 1, 0)

    def test_stale_record_cannot_authorize_rewriting_its_payload(self):
        record = encode_record(9, 1, zlib.crc32(b'b' * 64))
        self.flash[RECORDS[0]:RECORDS[0] + len(record)] = record
        self.assertEqual(boot_selection(self.flash), (0, None))
        with self.assertRaisesRegex(ValueError, 'stale record'):
            plan(self.flash, self.b)

    def test_rejects_short_dump_and_wrong_slot_link_address(self):
        with self.assertRaises(ValueError):
            plan(self.flash[:-1], self.b)
        with self.assertRaises(ValueError):
            plan(self.flash, self.a)
