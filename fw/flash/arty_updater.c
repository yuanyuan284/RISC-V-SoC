#include <stddef.h>
#include <stdint.h>
#include "flash_writer.h"

#define UART_REG(o) (*(volatile uint32_t *)(0x40001000u + (o)))
#define FLASH_READ_BASE 0x30000000u
#define PAYLOAD_BUF ((uint8_t *)0x80000000u)
#define PAYLOAD_MAX 45056u
#ifndef UART_DIVISOR
#define UART_DIVISOR 216u
#endif

static void put_byte(uint8_t byte) {
    while (UART_REG(0x40) & 2u) {}
    UART_REG(0x4c) = byte;
}

static void put_u32(uint32_t value) {
    for (unsigned i = 0; i < 4; ++i) put_byte((uint8_t)(value >> (8u * i)));
}

static uint8_t get_byte(void) {
    while (UART_REG(0x80) & 1u) {}
    return (uint8_t)UART_REG(0x8c);
}

static uint32_t get_u32(void) {
    uint32_t value = 0;
    for (unsigned i = 0; i < 4; ++i)
        value |= (uint32_t)get_byte() << (8u * i);
    return value;
}

static uint32_t crc_step(uint32_t crc, uint8_t byte) {
    crc ^= byte;
    for (unsigned i = 0; i < 8; ++i)
        crc = (crc >> 1) ^ (0xedb88320u & (0u - (crc & 1u)));
    return crc;
}

static uint8_t read_flash_byte(uint32_t offset) {
    volatile const uint32_t *word =
        (volatile const uint32_t *)(FLASH_READ_BASE + (offset & ~3u));
    return (uint8_t)(*word >> (8u * (offset & 3u)));
}

static uint32_t flash_crc32(uint32_t offset, uint32_t length) {
    uint32_t crc = 0xffffffffu;
    uint32_t pos = 0;
    while (pos < length && ((offset + pos) & 3u)) {
        crc = crc_step(crc, read_flash_byte(offset + pos));
        ++pos;
    }
    while (pos + 4u <= length) {
        uint32_t word = *(volatile const uint32_t *)(FLASH_READ_BASE + offset + pos);
        for (unsigned lane = 0; lane < 4; ++lane)
            crc = crc_step(crc, (uint8_t)(word >> (8u * lane)));
        pos += 4u;
    }
    while (pos < length) {
        crc = crc_step(crc, read_flash_byte(offset + pos));
        ++pos;
    }
    return crc ^ 0xffffffffu;
}

void boot_main(void) {
    __asm__ volatile ("csrci mstatus, 8\ncsrw mie, zero");
    *(volatile uint32_t *)0x02000000u = 0u; /* CLINT MSIP */
    *(volatile uint32_t *)0x0c002000u = 0u; /* PLIC enable */
    UART_REG(0x00) = UART_DIVISOR;
    while (!(UART_REG(0x80) & 1u)) (void)UART_REG(0x8c);

    const char *banner = "UPDATER READY\r\n";
    while (*banner) put_byte((uint8_t)*banner++);

    for (;;) {
        uint8_t cmd = get_byte();
        if (cmd == 'Q') {
            put_byte('O');
            put_byte('K');
        } else if (cmd == 'E') {
            uint32_t addr = get_u32();
            int rc = flash_erase_sector(addr);
            if (rc == FLASH_OK) {
                put_byte('O');
            } else {
                put_byte('F');
                put_byte((uint8_t)(-rc));
            }
        } else if (cmd == 'P') {
            uint32_t addr = get_u32();
            uint32_t length = get_u32();
            uint32_t expected_crc = get_u32();
            if (length == 0u || length > PAYLOAD_MAX) {
                put_byte('F');
                put_byte(10u);
                continue;
            }
            put_byte('H');
            uint32_t crc = 0xffffffffu;
            for (uint32_t i = 0; i < length; ++i) {
                uint8_t b = get_byte();
                PAYLOAD_BUF[i] = b;
                crc = crc_step(crc, b);
                if (((i + 1u) & 7u) == 0u || i + 1u == length) put_byte('A');
            }
            if ((crc ^ 0xffffffffu) != expected_crc) {
                put_byte('F');
                put_byte(11u);
                continue;
            }
            int rc = flash_program_bytes(addr, PAYLOAD_BUF, length);
            if (rc != FLASH_OK) {
                put_byte('F');
                put_byte((uint8_t)(-rc));
                continue;
            }
            uint32_t readback_crc = flash_crc32(addr, length);
            if (readback_crc != expected_crc) {
                put_byte('F');
                put_byte(12u);
                continue;
            }
            put_byte('O');
            put_u32(readback_crc);
        } else if (cmd == 'C') {
            uint32_t addr = get_u32();
            uint32_t length = get_u32();
            if (addr >= 0x1000000u || length == 0u || length > 0x1000000u - addr) {
                put_byte('F');
                put_byte(10u);
                continue;
            }
            uint32_t crc = flash_crc32(addr, length);
            put_byte('O');
            put_u32(crc);
        } else if (cmd == 'R') {
            uint32_t addr = get_u32();
            uint32_t length = get_u32();
            if (addr >= 0x1000000u || length == 0u || length > 0x1000000u - addr) {
                put_byte('F');
                put_byte(10u);
                continue;
            }
            put_byte('O');
            for (uint32_t pos = 0; pos < length; pos += 256u) {
                uint32_t chunk = length - pos;
                if (chunk > 256u) chunk = 256u;
                while (get_byte() != 'G') {}
                for (uint32_t j = 0; j < chunk; ++j)
                    put_byte(read_flash_byte(addr + pos + j));
            }
        }
    }
}
