// Host driver for the protocol emulator chip, in plain C99.
// It needs one function from the platform: an SPI transfer in mode 0, MSB first,
// SCK at most clk / 4, chip select low for the whole buffer. On the RP2350 that is
// spi_write_read_blocking() between two gpio_put() calls on CS.
// Untested on hardware so far: test/host_tb.sv plays the bytes it produces into the RTL.
#ifndef PROTOEMU_H
#define PROTOEMU_H
#include <stddef.h>
#include <stdint.h>

#define PE_WORDS 38                       // size of an image made by asm.py

typedef struct {
    void (*spi)(void *ctx, const uint8_t *tx, uint8_t *rx, size_t n);   // rx may be NULL
    void *ctx;
} pe_dev;

// Status word of an engine, see README.md
#define PE_TX_OVERFLOW (1u << 15)
#define PE_TX_FULL     (1u << 14)
#define PE_TX_EMPTY    (1u << 13)
#define PE_WAITING     (1u << 12)
#define PE_RUNNING     (1u << 11)
#define PE_RX_OVERFLOW (1u << 10)
#define PE_RX_EMPTY    (1u << 9)
#define PE_FAILED      (1u << 8)          // a check instruction halted the engine
#define PE_TX_LEVEL(s) (((s) >> 4) & 15u)
#define PE_RX_LEVEL(s) ((s) & 15u)

void     pe_write(pe_dev *d, int eng, uint8_t addr, const uint16_t *w, size_t n);   // words, address counts up
void     pe_load(pe_dev *d, int eng, const uint16_t img[PE_WORDS]);                 // leaves the engine stopped
void     pe_start(pe_dev *d, int eng);                                              // soft reset, then run
void     pe_stop(pe_dev *d, int eng);
uint16_t pe_status(pe_dev *d, int eng);
size_t   pe_send(pe_dev *d, int eng, const uint8_t *b, size_t n);   // as many as fit now; returns how many
size_t   pe_recv(pe_dev *d, int eng, uint8_t *b, size_t max);       // what has arrived; returns how many
#endif
