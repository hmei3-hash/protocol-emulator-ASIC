# Protocol Emulator ASIC: write-up

*Draft, 2026-12-17. Entry to Jane Street's protocol emulator ASIC competition. IHP 130 nm, Tiny Tapeout, 8x4 tiles.*

## In one paragraph
The chip has two small engines that only know how to wait for a pin, read a bit, write a bit and count clocks, each instruction taking an exact number of clocks. A protocol is a program of at most 32 instructions, loaded over SPI by a host such as the RP2350 on the Tiny Tapeout board. A configurable **Protocol ALU** next to each engine does CRCs, parity, line codes and bit stuffing, so these need no new hardware either. A **recorder** stores a line with clock accuracy and plays it back to the engines, so the host can try many settings on one recording: a program that meets something its protocol forbids halts itself with the new `check` instruction. To show that the chip runs protocols it was not designed for, we froze the RTL and then added SPI modes 1 to 3, JTAG, SWD and PS/2 with programs only. All of them pass on the gate-level netlist of the final layout.

## The chip
| Block | What it does |
|---|---|
| Engine (x2) | 16-bit instructions, PC, X and Y counters, 8-bit shift registers in and out, 5 output and 5 input pins. Every instruction takes 1 + delay ticks; a tick is 1 to 65536 clocks |
| Protocol ALU (x2) | every single bit passes through it: an 8-entry lookup table (NRZI, Manchester, inversion), a CRC of 1 to 16 bits with any polynomial, a run counter for bit stuffing |
| FIFOs (2 per engine) | 8 bytes each way between host and engine |
| Host port | SPI target. Loads programs and settings, moves bytes in bursts of about 32 clocks per byte. Two ready pins let the host start its own DMA |
| Recorder | IHP SRAM macro, 256 entries of `{4 line levels, duration}`. Records only changes, so the time resolution is one clock at any data rate |
| Pins | 5 outputs, 5 inputs, 8 bidirectional pins with open-drain or push-pull drivers, assignable to either engine |

Instruction set: `docs/isa.md`. Register map, pins and host steps: `README.md`. Every design decision with its measured reason: `DECISIONS.md`.

**Final layout**: 166 177 µm² of cells, 16 % of 8x4 tiles, 62.5 MHz met in the slowest corner, 8.9 mW, 0 timing violations, Tiny Tapeout precheck passed, all chip tests pass on the gate-level netlist.

## Reprogrammability: what runs
Every entry is tested at the chip pins, in RTL and on the gate-level netlist, against a model of the other side written from the protocol's specification.

| Protocol | How it was added |
|---|---|
| UART 8N1 / 8E1, full duplex, up to 115200 baud | planned |
| SPI controller, mode 0, 6.25 Mbit/s full duplex | planned |
| I2C controller, read and write, clock stretching | planned |
| Manchester, USB-style and CAN-style packets (CRC, bit stuffing, line code; encoding only, not complete USB or CAN) | planned |
| SPI and I2C on the two engines at the same time | planned |
| **SPI modes 1, 2, 3** | **program only, RTL frozen** |
| **JTAG** controller: IDCODE, instruction register, BYPASS, reset | **program only, RTL frozen** |
| **SWD** controller: line reset, DPIDR, register writes read back, a request with wrong parity is ignored | **program only, RTL frozen** |
| **PS/2** both ways; engine 0 acts as a keyboard while engine 1 reads it | **program only, RTL frozen** |

Two observations from writing these. The USB-style and CAN-style packet programs have the same structure; only the ALU settings, CRC length, bit order and inversion differ. And the SPI bit loop depends only on CPOL xor CPHA: modes 1 and 2 share one loop, modes 0 and 3 another, and only the idle level of the clock differs.

Limits: 32 instructions per program, 5 pins in and out per engine, at most one bit per clock. Faster protocols, such as 10 Mbit Ethernet, do not fit.

## Record once, guess many
The competition names hardware debugging and reverse engineering as the uses. A common problem there is a line you can tap but whose settings you don't know. The chip handles it like this:

1. **Record.** The recorder stores the line once. The device on the other side does not have to do anything again.
2. **Guess.** The host loads a UART receiver with `check` instructions into each engine and sets one guess: bit rate, data bits, parity, polarity.
3. **Eliminate.** The recording is played into both engines. Each bit is sampled twice; if the two samples differ, an edge fell inside the bit and the guess is wrong. A wrong start, stop or parity bit also fails a `check`. The engine halts by itself, with no host involved between bits.
4. Repeat with the next guess. The engines that are still alive and received bytes are the answer. Load that setting into an engine and talk to the device.

**Measured in simulation:** 60 settings (6 bit rates, 5 formats, 2 polarities), recordings of 8 text bytes, sender up to 1 % off its nominal rate: **29 of 29 random recordings identified correctly**. One search takes 15 ms for a 115200 baud recording and 80 to 90 ms for 9600 baud.

**Limits.** Only UART is guessed. SPI and I2C carry their own clock, so nothing needs guessing: the same recording is simply read by sniffer programs (tested). The recorder holds 256 changes, about 35 UART bytes or 10 I2C bytes. It is an addition aimed at reverse engineering; the competition does not ask for automatic identification.

## Verification
The aim was that no claim in this document rests on one kind of test only.

| Layer | What it does |
|---|---|
| Reference model | `engine_tb` runs random programs on one engine and compares every pin, register and FIFO with a model written from the instruction set, clock by clock, with new random data every night |
| Specification models | the devices on the other side (SPI target in any mode, I2C target with clock stretching, JTAG TAP, ARM SWD port, PS/2 keyboard and host) are written from their specifications, not from our programs |
| Netlists | the chip tests run on the netlist of two Yosys versions and on the gate-level netlist of the final layout |
| Formal proofs | 5 modules (FIFO, delay counter, host port, Protocol ALU, recorder), with yosys-smtbmc |
| Injected bugs | 45 hand-made bugs, each a likely mistake; the suite must catch every one, and does |
| Project rules | checks that turn past mistakes into rules, such as "the ISA document gives the encoding the assembler produces" |
| Host driver | the SPI bytes that the C driver sends are played unchanged into the RTL, which must then send the right UART bytes |
| Gated merge | `main` only receives commits whose CI is green, including layout, precheck, gate-level tests and limits on area, speed and power |

**Bugs that only a particular layer found** (good evidence that the layers are not redundant):

| Bug | Found by | Lesson made into a check |
|---|---|---|
| `WRAP_TOP = '1` became 1 instead of 31 in one Yosys version | netlist simulation; RTL was fine | rule against unsized fill in the RTL |
| Inverting a received CRC bit also reached the run counter | packet test at the chip pins; the reference model had the same mistake | the model is written from the specification, never from the RTL; bug added to the injected set |
| The I2C read program moved SDA and SCL at the same clock edge | only the gate-level netlist of the layout | the RTL test now fails if two bus lines change within half a clock |
| The UART guess sampled too close to the bit edges | new random data in nightly CI | equal margins on both sides; every kind of `check` forced into every random run |
| Reading the recorder status at its command address stopped the recorder | chip test | the host port has no read/write bit, so addresses are read-only or write-only |
| The ISA document said side-set acts one tick early | the PS/2 timing monitor | document corrected; the timing is now stated in `docs/isa.md` |
| A soft reset pulls an open-drain clock low, and another engine on the bus halts | PS/2 test with two engines | host procedure in `README.md`: turn drivers off first |

One setting we changed on purpose: the flow's default clock uncertainty of 0.25 ns applied to hold as well as setup, which put a hold buffer on almost every flip-flop (1034). With 0.05 ns for hold, and the derate and hold margins kept, 79 remain and the cell area drops by 8.5 % (reason in `DECISIONS.md`).

Tool problems we met, each recorded: Verilator 5.020 misses some updates in testbenches (used for lint only); latch timing needed a zero resizer margin; LibreLane 3.1.0rc1 reports a false short over the SRAM macro, which we checked against the macro's own layout before switching that one report off. LVS and the precheck still check the real layout.

## Risks and open points
- The SRAM power connection follows Tiny Tapeout's example, which says it is not yet proven in silicon. The engines do not depend on the recorder.
- Every result is from simulation; nothing has been measured on silicon.
- The C host driver (`host/`) is tested by playing the SPI bytes it produces into the RTL; it has not run on an RP2350 yet. Reads (MISO) are tested only through the SystemVerilog host, which builds transfers the same way.
- Power is reported by the layout tools, not measured.

## How it was built, and the use of AI
The competition asks entrants to describe AI use. This project was built with Claude (Anthropic) working as an agent in the repository.

*Draft for Hongyi to check line by line.*

- **Hongyi:** the choice, made together with Claude, of a PIO-style, cycle-exact engine; the first datapath and control table, drawn by hand; the logic of the FIFO, derived step by step; the idea of the Protocol ALU; the decisions recorded in `DECISIONS.md`, such as features first and optimization later, the memory plan, the license, and not extending protocol guessing beyond UART.
- **Claude:** most of the RTL, all testbenches and device models, the assembler, the formal proofs, the CI and tooling, the debugging of the layout flow, and the first drafts of the documents.
- **How it was controlled:** `AGENTS.md` sets the rules for the agent: one task per branch, a test with every change, never weakening a test to pass it, and merging only with green CI. Questions about external behaviour, limits or dropped features go to Hongyi. Every mistake becomes an automatic check (table above). Numbers in this document come from the tools, not from opinion.

## Repository map
`src/` RTL · `test/` testbenches and `run.py` · `formal/` proofs · `programs/` protocol programs · `asm.py` assembler · `host/` C driver · `docs/isa.md` instruction set · `DECISIONS.md` decisions · `AGENTS.md` how the agent works
