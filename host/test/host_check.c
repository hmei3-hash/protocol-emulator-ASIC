// Runs the driver with an SPI function that writes each transfer as one line of
// hex bytes, ended by 100 (not a byte). test/host_tb.sv plays these lines into the RTL and checks the UART output.
// Status reads return 0 here, so the driver sees empty FIFOs.
#include <stdio.h>
#include "../protoemu.h"
#include "uart_tx.h"

static void spi_log(void *ctx, const uint8_t *tx, uint8_t *rx, size_t n) {
    FILE *f = ctx;
    for (size_t i = 0; i < n; i++) { fprintf(f, "%02x ", tx[i]); if (rx) rx[i] = 0; }
    fputs("100\n", f);
}

int main(void) {
    pe_dev d = { spi_log, stdout };
    const uint8_t msg[8] = { 'H', 'i', ' ', 'c', 'h', 'i', 'p', '!' };
    pe_load(&d, 0, uart_tx);
    pe_start(&d, 0);
    return pe_send(&d, 0, msg, sizeof msg) == sizeof msg ? 0 : 1;
}
