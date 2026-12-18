#include "protoemu.h"

static uint8_t addr_of(int eng, uint8_t a) { return (uint8_t)(a | (eng ? 0x40 : 0x00)); }

void pe_write(pe_dev *d, int eng, uint8_t addr, const uint16_t *w, size_t n) {
    uint8_t buf[1 + 2 * 32];
    if (n > 32) n = 32;
    buf[0] = addr_of(eng, addr);
    for (size_t i = 0; i < n; i++) { buf[1 + 2 * i] = (uint8_t)(w[i] >> 8); buf[2 + 2 * i] = (uint8_t)w[i]; }
    d->spi(d->ctx, buf, NULL, 1 + 2 * n);
}

static void write1(pe_dev *d, int eng, uint8_t addr, uint16_t v) { pe_write(d, eng, addr, &v, 1); }

void pe_load(pe_dev *d, int eng, const uint16_t img[PE_WORDS]) {
    const uint16_t cfg[5] = { img[35], img[36], img[32], img[33], img[34] };   // 0x06 divider, 0x07 pins, 0x08-0x0A ALU
    write1(d, eng, 0x05, 0x0002);                                               // stop, soft reset
    pe_write(d, eng, 0x20, img, 32);                                            // program
    pe_write(d, eng, 0x06, cfg, 5);
    write1(d, eng, 0x0C, img[37]);                                              // uio drivers, whole chip
}

void pe_start(pe_dev *d, int eng) { write1(d, eng, 0x05, 0x0003); }
void pe_stop(pe_dev *d, int eng)  { write1(d, eng, 0x05, 0x0002); }

uint16_t pe_status(pe_dev *d, int eng) {
    uint8_t tx[3] = { addr_of(eng, 0x02), 0, 0 }, rx[3] = { 0, 0, 0 };
    d->spi(d->ctx, tx, rx, 3);
    return (uint16_t)(rx[1] << 8 | rx[2]);
}

size_t pe_send(pe_dev *d, int eng, const uint8_t *b, size_t n) {
    uint8_t buf[1 + 8];
    size_t room = 8 - PE_TX_LEVEL(pe_status(d, eng));
    if (n > room) n = room;
    if (n == 0) return 0;
    buf[0] = addr_of(eng, 0x00);
    for (size_t i = 0; i < n; i++) buf[1 + i] = b[i];
    d->spi(d->ctx, buf, NULL, 1 + n);
    return n;
}

size_t pe_recv(pe_dev *d, int eng, uint8_t *b, size_t max) {
    uint8_t tx[1 + 8] = { 0 }, rx[1 + 8];
    size_t n = PE_RX_LEVEL(pe_status(d, eng));            // read only what is there
    if (n > max) n = max;
    if (n == 0) return 0;
    tx[0] = addr_of(eng, 0x01);
    d->spi(d->ctx, tx, rx, 1 + n);
    for (size_t i = 0; i < n; i++) b[i] = rx[1 + i];
    return n;
}
