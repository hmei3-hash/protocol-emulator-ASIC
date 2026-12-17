# protocol-emulator-ASIC

![test](../../actions/workflows/test.yaml/badge.svg) ![gds](../../actions/workflows/gds.yaml/badge.svg) ![docs](../../actions/workflows/docs.yaml/badge.svg)

A reprogrammable protocol emulator chip for Jane Street's [protocol emulator ASIC competition](https://blog.janestreet.com/protocol-emulator-asic-competition/), targeting IHP 130nm via Tiny Tapeout.

Small, cycle-exact I/O engines (PIO-style) run tiny programs to bit-bang protocols like UART, SPI and I2C, so new protocols need new software, not new silicon. A small configurable **Protocol ALU** sits between the shift registers and the pins and does what plain bit-banging cannot: CRCs, parity, bit stuffing and line codes.

**Status:** one engine, transmit and receive (one direction at a time unless the protocol is clocked, as SPI is). Working in RTL and post-synthesis simulation: UART 8N1 and 8E1 both ways, also at 115200 baud; SPI controller, full duplex; I2C controller, read and write, with clock stretching; Manchester transmit; packets with CRC, bit stuffing and line code both ways in two formats (USB-style and CAN-style). These two test the encoding only, they are not complete USB or CAN.

How AI agents work here: `AGENTS.md`. Design decisions: `DECISIONS.md`.

## Files
`src/`
- `tt_um_hmei3_protocol_engine.sv`: Tiny Tapeout top level
- `host_loader.sv`: SPI target for program, configuration, data and status
- `engine.sv`: engine (PC, X, Y, shift registers, delay, pins)
- `protocol_alu.sv`: Protocol ALU (LUT, CRC, run counter)
- `control.sv`: instruction decoder
- `fifo.sv`, `delay_counter.sv`, `instructmem.sv`: FIFO, per-instruction delay, 32 x 16-bit program memory (latches, `clock_gate.sv`)

`asm.py`: assembler. `programs/`: protocol programs (`.asm`) and their assembled images (`.mem`)

`test/`
- `fifo_tb.sv`: random push / pop compared with a queue
- `engine_tb.sv`: random programs compared with a reference model every cycle
- `top_tb.sv`: chip-level test, loading and UART transmit
- `proto_tb.sv`: chip-level test of the UART, Manchester and packet programs
- `bus_tb.sv`: chip-level test of SPI and I2C against bus targets, and of the clock divider
- `run.py`: runs everything with open-source tools. `runlab.do`: the same testbenches in ModelSim

## Tests
Every push runs, in GitHub Actions: all testbenches with fixed and new random data, the assembler checks, lint, project rules, formal proofs of four modules (`formal/`), the chip tests on the synthesized netlist, and a set of injected bugs that the tests must catch. Changes to the design also build the GDS, check speed, area and power against `ppa_budget.json`, run the Tiny Tapeout precheck, and repeat the chip tests on the final gate-level netlist.

Locally: `python test/run.py verify` runs everything and writes `reports/verify.md`. `python test/run.py --help` lists the parts and the tools they need.

ModelSim, from the `test` folder: `do runlab.do`

Assemble: `python asm.py programs/usb_tx.asm`

Circuit diagrams, drawn from the RTL by Yosys, netlistsvg and ELK: `python tools/schematic.py`, or the `schematics` artifact of the latest `schematic` run in GitHub Actions.

## Instructions
`[15:13] opcode | [12:8] delay | [7:5] sub | [4:0] data`. Each takes 1 + delay clocks. Undefined encodings do nothing. The exact encoding is at the top of `src/control.sv`.

| Instruction | Effect |
|---|---|
| `set pins\|x\|y, v` | load a constant |
| `wait 0\|1, pin` | wait until an input pin has this level |
| `in pin [lut] [track] [inv] [drop\|skip]` | sample one bit into the input shift register |
| `out pins\|x\|y, n` | n bits from the output shift register, LSB first |
| `out bit\|crc\|~crc\|stuff [lut] [track]` | one bit through the Protocol ALU to pin 0 |
| `out half` | second half of a bit, from the LUT |
| `pull [rev]` | next TX byte, waits while there is none |
| `push [rev\|x]` | received byte (or X) to the RX FIFO, never waits |
| `init` | CRC start value, run counter and line state |
| `jmp [x--\|y--\|bit\|stuff\|crc\|txempty,] a` | jump: X or Y not 0, last bit 1, stuff bit due, CRC not 0, TX FIFO empty |

**Ticks.** The engine lives in ticks of `divider + 1` clocks, so every time above is in ticks.

**Side-set.** If enabled, each instruction also sets pin 1 (`side 0|1`) from its first tick on, even while it waits. Its delay is then at most 15. SPI and I2C use it for the clock line.

`lut` sends the bit through the 8-entry truth table, `track` feeds it to the CRC and the run counter. `drop` keeps a bit out of the received byte, `skip` also out of the CRC.

## Host SPI
Mode 0, MSB first, 24 bits per frame: 8-bit address, 16-bit data. SCK at most clk / 4.

| Address | Meaning |
|---|---|
| `0x00` | push data[7:0] into the TX FIFO |
| `0x01` | remove the RX byte returned in this frame |
| `0x05` | control: bit 0 run, bit 1 engine soft reset (pulse, also empties both FIFOs) |
| `0x06` | clocks per tick - 1 |
| `0x07` | pins: [4:0] open drain on `uio`, [9:5] push-pull output on `uio`, [14:10] input from `uio` instead of `ui_in`, [15] side-set |
| `0x08` | ALU: [7:0] LUT, [10:8] stuffing limit, [11] count only 1s |
| `0x09`, `0x0A` | ALU: CRC polynomial, CRC start value (both left-aligned) |
| `0x20`-`0x3F` | program word 0-31 |

MISO returns, in every frame, 8 status bits `{TX overflow, TX full, TX empty, waiting at pull, run, TX level[2:0]}` and then 16 bits `{RX valid, RX overflow, 000, RX level[2:0], RX byte}`.

Known limit: one frame moves one byte, about 100 clocks at the fastest SCK, so a UART at 8 clocks per bit can outrun the host on long back-to-back transfers.
