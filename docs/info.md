## How it works

Two small programmable engines work side by side. Each runs a 32-word program and drives or samples pins with cycle-exact timing, so a new protocol needs a new program, not new hardware. Every instruction takes 1 + delay clocks.

Single bits pass through a configurable Protocol ALU: an 8-entry truth table (line codes such as NRZI and Manchester), a CRC of up to 16 bits with any polynomial (also parity), and a run-length counter that tells the program when a stuffed bit is due.

A host loads the program and the ALU configuration over SPI and exchanges bytes through two 8-byte FIFOs per engine. A recorder stores up to four lines with clock accuracy in an SRAM and plays them back to the engines. The host can so try many protocols and settings on one recording: a program halts itself when the line breaks the rules of its protocol.

The instruction set and the register map are in the repository README and in `docs/datasheet.pdf`.

## How to test

The program is lost at power-down. After reset, over SPI (mode 0, MSB first, SCK at most clk / 4):

1. Write the 38 words of a `programs/*.mem` file: words 0-31 to addresses `0x20`-`0x3F`, words 32-34 to `0x08`-`0x0A`, word 35 to `0x06`, word 36 to `0x07`, word 37 to `0x0C`.
2. Write `0x0001` to address `0x05` to start.
3. Write bytes to address `0x00` to send them. Read received bytes from address `0x01`.

With `uart_tx.mem`, the bytes appear on `OUT0` as UART 8N1 at clk / 8 baud. With `uart_rx.mem`, connect the UART signal to `IN0`. With `spi_ctrl.mem`: MOSI `OUT0`, SCK `OUT1`, CS_n `OUT2`, MISO `IN0`. With the I2C programs: SDA `IO0`, SCL `IO1`, both with pull-ups.

A C driver for the host is in `host/protoemu.c`: `pe_load()`, `pe_start()`, `pe_send()`, `pe_recv()`, `pe_status()`. It needs one SPI transfer function from the platform. `python asm.py -c programs/uart_tx.asm` writes the program as a C array.

## External hardware

- An SPI host, such as the RP2350 on the Tiny Tapeout demo board. It loads the program after every power-up and moves the data.
- For I2C, SWD and PS/2: pull-up resistors on the bidirectional pins used (for example 4.7 kOhm to the I/O supply).
- The device to talk to, connected to `OUT0`-`OUT4`, `IN0`-`IN4` or `IO0`-`IO7` as the program's comment says. Logic levels are those of the Tiny Tapeout board.
