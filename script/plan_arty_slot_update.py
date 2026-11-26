"""Plan an Arty A/B update from a complete Flash image. This tool only reads files."""
import argparse
import hashlib
import json
from pathlib import Path
import struct
import zlib

FLASH_SIZE = 0x1000000
SECTOR_SIZE = 0x10000
SLOTS = (0xe00000, 0xe10000)
RECORDS = (0xe20000, 0xe30000)
RECORD = struct.Struct('<4sIII')
MAX_GENERATION = 0x7fffffff


def image_crc(image, slot):
    if len(image) < RECORD.size:
        return None
    magic, size, entry, crc = RECORD.unpack_from(image)
    expected_entry = 0x30000000 + SLOTS[slot] + RECORD.size
    if (magic != b'XIP1' or not 0 < size <= 65520 or size % 4 or entry != expected_entry
            or size + RECORD.size > len(image)):
        return None
    return crc if zlib.crc32(image[RECORD.size:RECORD.size + size]) == crc else None


def decode_record(data):
    magic, sequence_slot, image_hash, crc = RECORD.unpack_from(data)
    generation = sequence_slot & MAX_GENERATION
    if magic != b'SLT1' or not generation or zlib.crc32(data[:12]) != crc:
        return None
    return generation, sequence_slot >> 31, image_hash


def encode_record(generation, slot, image_hash):
    prefix = struct.pack('<4sII', b'SLT1', generation | (slot << 31), image_hash)
    return prefix + struct.pack('<I', zlib.crc32(prefix))


def boot_selection(flash):
    records = [decode_record(flash[base:base + RECORD.size]) for base in RECORDS]
    checksums = [image_crc(flash[base:base + SECTOR_SIZE], slot) for slot, base in enumerate(SLOTS)]
    for index in sorted(range(2), key=lambda i: -records[i][0] if records[i] else 0):
        if records[index]:
            _, slot, digest = records[index]
            if checksums[slot] == digest:
                return slot, index
    return (0, None) if checksums[0] is not None else (None, None)


def plan(flash, image):
    if len(flash) != FLASH_SIZE:
        raise ValueError('Expected a complete 16 MiB Flash image')
    active, record_index = boot_selection(flash)
    if active is None:
        raise ValueError('No bootable image to preserve')
    slot = 1 - active
    digest = image_crc(image, slot)
    if digest is None or len(image) != RECORD.size + RECORD.unpack_from(image)[1]:
        raise ValueError('Image must have valid CRC, length and inactive-slot link address')
    records = [decode_record(flash[base:base + RECORD.size]) for base in RECORDS]
    if any(record and record[1:] == (slot, digest) for record in records):
        raise ValueError('A stale record already references this image')
    generation = max((r[0] for r in records if r), default=0) + 1
    if generation > MAX_GENERATION:
        raise ValueError('Record generation exhausted')
    index = 0 if record_index is None else 1 - record_index
    return {
        'active_slot': active, 'target_slot': slot,
        'payload_sector': [SLOTS[slot], SLOTS[slot] + SECTOR_SIZE],
        'record_sector': [RECORDS[index], RECORDS[index] + SECTOR_SIZE],
        'record_hex': encode_record(generation, slot, digest).hex(),
        'backup_sha256': hashlib.sha256(flash).hexdigest(),
        'image_sha256': hashlib.sha256(image).hexdigest(),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('backup', type=Path)
    parser.add_argument('image', type=Path)
    args = parser.parse_args()
    try:
        print(json.dumps(plan(args.backup.read_bytes(), args.image.read_bytes()), indent=2))
    except (OSError, ValueError) as error:
        parser.error(str(error))


if __name__ == '__main__':
    main()
