# protocol-emulator-ASIC

![test](../../actions/workflows/test.yaml/badge.svg) ![gds](../../actions/workflows/gds.yaml/badge.svg) ![docs](../../actions/workflows/docs.yaml/badge.svg)

A reprogrammable protocol emulator chip for Jane Street's [protocol emulator ASIC competition](https://blog.janestreet.com/protocol-emulator-asic-competition/), targeting IHP 130nm via Tiny Tapeout.

Small, cycle-exact I/O engines (PIO-style) run tiny programs to bit-bang protocols like UART, SPI and I2C, so new protocols need new software, not new silicon. A small configurable **Protocol ALU** sits between the shift registers and the pins and does what plain bit-banging cannot: CRCs, parity, bit stuffing and line codes.

**Record once, guess many.** The chip records an unknown line with clock accuracy and plays it back to its engines as often as the host likes. Each time they run another guess, and a program that meets something impossible in its protocol halts itself. 60 UART settings (bit rate, parity, data bits, polarity) take 15 ms for a 115200 baud recording and about 80 ms for 9600 baud. In simulation, 29 of 29 random recordings of 8 text bytes, with the sender up to 1 % off, were identified correctly.

**Status:** two independent engines and a recorder. Working in RTL and post-synthesis simulation: UART 8N1 and 8E1, full duplex without gaps, also at 115200 baud; SPI controller, modes 0 to 3, full duplex; I2C controller, read and write, with clock stretching; SPI and I2C at the same time; Manchester transmit; packets with CRC, bit stuffing and line code both ways in two formats (USB-style and CAN-style). These two test the encoding only, they are not complete USB or CAN.

**Added later with programs only, no change to the RTL:** SPI modes 1 to 3, JTAG (TAP state machine, IDCODE, BYPASS), SWD (line reset, DPIDR, register writes, parity), PS/2 both directions, one engine acting as a keyboard for the other. Each is tested against a model written from its specification (`test/ext_tb.sv`).

How AI agents work here: `AGENTS.md`. Design decisions: `DECISIONS.md`.

Taking over the work: `HANDOFF.md`. Layout pictures: `docs/layout/`. Datasheet: `docs/datasheet.pdf` (source `docs/datasheet/datasheet.html`, build `python tools/datasheet.py`). Write-up: `docs/writeup.md`. License: Apache-2.0 (`LICENSE`).

## Files
`src/`
- `tt_um_hmei3_protocol_engine.sv`: Tiny Tapeout top level
- `host_loader.sv`: SPI target for program, configuration, data and status
- `recorder.sv`, `trace_mem.sv`: recorder with the IHP SRAM macro (256 x 16 bits)
- `engine.sv`: engine (PC, X, Y, shift registers, delay, pins)
- `protocol_alu.sv`: Protocol ALU (LUT, CRC, run counter)
- `control.sv`: instruction decoder
- `fifo.sv`, `delay_counter.sv`, `instructmem.sv`: FIFO, per-instruction delay, 32 x 16-bit program memory (latches, `clock_gate.sv`)

`asm.py`: assembler (`-c` also writes a C array). `programs/`: protocol programs (`.asm`) and their assembled images (`.mem`). `host/`: C driver for the host, such as the RP2350

`test/`
- `fifo_tb.sv`: random push / pop compared with a queue
- `engine_tb.sv`: random programs compared with a reference model every cycle
- `top_tb.sv`: chip-level test, loading and UART transmit
- `proto_tb.sv`: chip-level test of the UART, Manchester and packet programs
- `recorder_tb.sv`: recorder alone, random lines at random speeds
- `rec_tb.sv`: chip-level test of "record once, guess many": UART, SPI and I2C recordings
- `duo_tb.sv`: both engines at the same time, bursts and ready pins
- `ext_tb.sv`: JTAG, SWD and PS/2, added after the RTL was frozen
- `host_tb.sv`: the SPI bytes that the C driver produces, played into the chip
- `bus_tb.sv`: chip-level test of SPI and I2C against bus targets, and of the clock divider
- `run.py`: runs everything with open-source tools. `runlab.do`: the same testbenches in ModelSim

`uvm/`: UVM environments for `fifo.sv` and the SPI target `host_loader.sv`, for example `python uvm/run_uvm.py fifo score` (needs `uvm/tools/get_verilator.sh`)

`closure/`: experiment on the SRAM load and slew faults with OpenROAD and IHP SG13G2, up to global routing. Not part of the tape-out flow

## Tests
Every push runs, in GitHub Actions: all testbenches with fixed and new random data, the assembler checks, lint, project rules, formal proofs of five modules (`formal/`), the chip tests on the synthesized netlist, and a set of injected bugs that the tests must catch. Changes to the design also build the GDS, check speed, area and power against `ppa_budget.json`, run the Tiny Tapeout precheck, and repeat the chip tests on the final gate-level netlist.

Locally: `python test/run.py verify` runs everything and writes `reports/verify.md`. `python test/run.py --help` lists the parts and the tools they need.

ModelSim, from the `test` folder: `do runlab.do`

Assemble: `python asm.py programs/usb_tx.asm`

Circuit diagrams, drawn from the RTL by Yosys, netlistsvg and ELK: `python tools/schematic.py`, or the `schematics` artifact of the latest `schematic` run in GitHub Actions.

## Instructions
`[15:13] opcode | [12:8] delay | [7:5] sub | [4:0] data`. Each takes 1 + delay clocks. Undefined encodings do nothing. Full description with the encoding: `docs/isa.md`.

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
| `check 0\|1\|crc` | halts the engine unless the last bit is 0 / 1, or the CRC is 0 |
| `check same, pin` | halts the engine unless the pin still has the level sampled last |
| `init` | CRC start value, run counter and line state |
| `jmp [x--\|y--\|bit\|stuff\|crc\|txempty,] a` | jump: X or Y not 0, last bit 1, stuff bit due, CRC not 0, TX FIFO empty |

**Ticks.** The engine lives in ticks of `divider + 1` clocks, so every time above is in ticks.

**Side-set.** If enabled, each instruction also sets pin 1 (`side 0|1`) from its first tick on, even while it waits. Its delay is then at most 15. SPI and I2C use it for the clock line.

`lut` sends the bit through the 8-entry truth table, `track` feeds it to the CRC and the run counter. `drop` keeps a bit out of the received byte, `skip` also out of the CRC.

## Recorder
Records inputs 0-3 of engine 0. An entry is `{levels[3:0], duration[11:0]}` in ticks, so only changes cost memory: 256 entries are about 35 UART bytes or 10 I2C bytes. Recording starts with the first change and ends when the memory is full or the lines are quiet for 4095 ticks. The clocks per tick may differ between recording and playing, so a slow recording can be played fast.

To guess a protocol: record; load a program with `check` instructions into each engine; write the guess (divider, parity, polarity); write `0x0006` to `0x0F`; wait for the end; read the status of both engines. An engine that is still alive and received bytes is a candidate. Of several candidates, a matching parity says more than none. `programs/guess_uart*.asm` and `programs/sniff_*.asm` are examples, `test/rec_tb.sv` shows the host side.

## Pitfalls for the host
- After a soft reset the pins of an engine are `00001`. On an open-drain bus, pin 1 = 0 pulls the line low. To take an engine off a shared bus, first turn off its drivers (`0x0C`), then stop it; start a receiver on the same bus last.
- Side-set moves pin 1 at the same clock edge as the instruction moves other pins. A data line that must change some time after a clock edge needs an instruction of its own (`programs/ps2_dev.asm`).

Third-party files and their license: `LICENSES/`.

## Pins
| Pin | Function |
|---|---|
| `ui_in[4:0]` | engine inputs 0-4 |
| `ui_in[5]`, `[6]`, `[7]`, `uo_out[7]` | host SCK, MOSI, CS_n, MISO |
| `uo_out[4:0]` | engine outputs 0-4 |
| `uo_out[5]`, `[6]` | ready, engine 0 and 1: ask the host for a transfer, for example to start its DMA |
| `uio[4:0]`, `uio[7:5]` | bidirectional, engine pins 0-4 and 0-2 |

## Host SPI
Mode 0, MSB first, SCK at most clk / 4. A transfer is an 8-bit address and then any number of data units. FIFO addresses move bytes, all others 16-bit words with an address that counts up, so a program loads in one transfer. Address bit 6 selects the engine.

| Address | Meaning |
|---|---|
| `0x00` | write bytes into the TX FIFO (8 deep) |
| `0x01` | read bytes from the RX FIFO (8 deep) |
| `0x02` | read status `{TX overflow, TX full, TX empty, waiting at pull, run, RX overflow, RX empty, check failed, TX level[3:0], RX level[3:0]}` |
| `0x05` | control: bit 0 run, bit 1 soft reset (pulse, also empties both FIFOs), bit 2 apply to both engines |
| `0x06` | clocks per tick - 1 |
| `0x07` | [4:0] input i from `uio[i]` instead of `ui_in[i]`, [5] inputs 0-2 from `uio[7:5]`, [6] inputs 0-3 from the recorder, [12:8] invert input i, [15] side-set |
| `0x08` | ALU: [7:0] LUT, [10:8] stuffing limit, [11] count only 1s |
| `0x09`, `0x0A` | ALU: CRC polynomial, CRC start value (both left-aligned) |
| `0x0B` | ready pin: [0] room for 4 bytes to send, [1] 4 bytes received, [2] anything received |
| `0x0C` | whole chip: `uio` drivers, [7:0] open drain, [15:8] push-pull |
| `0x0D` | whole chip: engine that owns an output, [7:0] `uio`, [12:8] `uo_out` |
| `0x0E` | recorder: clocks per tick - 1 |
| `0x0F` | write recorder command: [1:0] 1 record, 2 play, 0 stop; [2] also reset and start the engines that listen |
| `0x10` | read recorded entries one after another (stop first) |
| `0x11` | write entries, to play something the chip did not record |
| `0x12` | read recorder status `{recording, playing, waiting for a change, 0, entries[11:0]}` |
| `0x20`-`0x3F` | program word 0-31 |

An address is either written or read, never both: the port has no read/write bit.

While the address comes in, MISO returns a summary, engine 1 in the upper and engine 0 in the lower half: `{overflow, TX full, waiting at pull, RX not empty}`.
