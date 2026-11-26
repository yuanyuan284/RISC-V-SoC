#ifndef ARTY_SLOTS_H
#define ARTY_SLOTS_H

#include <stdint.h>

/* Verified empty 64 KiB uniform sectors on onboard S25FL128S1 (0x000000..0xa1ffff occupied). */
#define ARTY_SLOT_A 0x30e00000u
#define ARTY_SLOT_B 0x30e10000u
#define ARTY_RECORD_A 0x30e20000u
#define ARTY_RECORD_B 0x30e30000u
#define ARTY_RECORD_MAGIC 0x31544c53u /* SLT1 */

/* SLT1, generation (low 31 bits) and slot, image CRC, record CRC. */
static int arty_read_record(uint32_t address, uint32_t *generation, uint32_t *image_crc) {
    volatile const uint32_t *record = (volatile const uint32_t *)(uintptr_t)address;
    if (record[0] != ARTY_RECORD_MAGIC) return -1;
    uint32_t sequence_slot = record[1];
    uint32_t sequence = sequence_slot & 0x7fffffffu;
    if (!sequence) return -1;
    const uint32_t words[] = {ARTY_RECORD_MAGIC, sequence_slot, record[2]};
    uint32_t crc = 0xffffffffu;
    for (unsigned i = 0; i < 3; ++i)
        for (unsigned lane = 0; lane < 4; ++lane)
            crc = crc_byte(crc, (uint8_t)(words[i] >> (8u * lane)));
    if ((crc ^ 0xffffffffu) != record[3]) return -1;
    *generation = sequence;
    *image_crc = words[2];
    return (int)(sequence_slot >> 31);
}

static uint32_t arty_slot_address(int slot) {
    return slot ? ARTY_SLOT_B : ARTY_SLOT_A;
}

#endif
