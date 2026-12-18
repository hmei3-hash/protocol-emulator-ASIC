# Decisions

Newest first. Only the architect changes a decision. Measured numbers are from the GDS of commit ccc1d56 unless stated.

## Open
(none)

## Made
- **2026-12-17 Tiles 8x4**, because the competition page says: "Set the tile size in `info.yaml` to 8x4." On the larger die, routing made the wires from the SRAM outputs longer than placement estimated (up to 12 % over their load limit in the fast corner). Tried without success: more capacitance margin, macro in the middle, placement density 75 %, a 400 um wire limit. Fix: design repair after global routing (`RUN_POST_GRT_DESIGN_REPAIR`, marked experimental in LibreLane). GDS (886f68b): 166177 um2 of cells, 16 % utilization, 62.5 MHz met in the slowest corner, 8.9 mW, 0 violations, 51 hold buffers, precheck and gate-level tests green. The register after the SRAM output (the fallback) was not needed; a version that reads two entries ahead, so play keeps one entry per clock, is on branch `b/sram-reg`.
- **2026-12-17 Hold uncertainty 0.05 ns** instead of the default 0.25 ns, which applies to setup and hold alike. Setup keeps 0.25 ns. Reason: the 0.25 ns is a jitter allowance; a hold check compares one clock edge with itself, the clock tree is analysed with its real skew after CTS, and the 5 % derate and the hold margins (0.1 / 0.05 ns) stay. GDS: hold buffers 1034 -> 79, cells 183033 -> 167487 um2 (-8.5 %), power 9.2 -> 9.2 mW, worst hold slack 0.099 ns, no violations, precheck and gate-level tests green. Risk: a hold failure cannot be fixed by a slower clock. File: `src/constraints.sdc`.
- **2026-12-17 Spare area left unused.** The chip uses 37 % of 8x2 tiles (16 % of 8x4 since the move to 8x4). More engines or a second SRAM were considered and not done: one month left, and a smaller chip scores nothing.
- **2026-12-17 License: Apache-2.0**, as in the Tiny Tapeout template (decided by Hongyi).
- **2026-12-17 Host driver in C**, platform-independent. It is tested by playing the bytes it sends into the RTL (`test/host_tb.sv`), not yet on a board.
- **2026-12-17 RTL frozen for new protocols.** SPI modes 1-3, JTAG, SWD and PS/2 are added as programs only, to show reprogrammability on protocols the design did not plan for. Any RTL change from here needs a measured reason.
- **2026-12-17 Recorder memory: SRAM macro** `RM_IHPSG13_1P_256x16_c2_bm_bist`, set up as in the Tiny Tapeout example. Synthesis estimate of the whole chip: 159523 um2 with 256 entries in SRAM, 181371 um2 with 64 entries in latches. GDS with two engines and SRAM: 183033 um2, 40 % of 8x2 tiles, 62.5 MHz met in the slowest corner, 9.2 mW, no violations. Risk: the example says its power scheme is not yet proven in silicon. The engines do not depend on the recorder. The IR drop report is off: since LibreLane 3.1.0rc1 it stops at a false short over the macro (reason in `src/config.json`).
- **2026-12-17 Recording stores changes, not samples:** levels and a duration. Time resolution is one clock at any data rate.
- **2026-12-17 `check`** halts an engine for good when a condition is not met. This is how a program says "not my protocol". It needs no host between bits.
- **2026-12-17 Two engines** with separate programs, configuration and FIFOs, no shared state. Outputs have an owner, inputs can be read by both.
- **2026-12-17 Host port** carries several units per transfer: about 32 clocks per byte instead of 100. FIFOs are 8 bytes deep. Two ready pins let the host use its own DMA; the chip has none.
- **2026-12-17 Limits raised for the second engine:** 190000 um2, 10 mW, 8x2 tiles.
- **2026-12-17 Features first.** Finish all planned functions, then optimize power, speed and area.
- **2026-12-17 Clock divider** 16 bits, integer, as an enable (tick). The clock is never divided or gated for it. Error at 115200 baud from 50 MHz: 0.5 %.
- **2026-12-17 Side-set** one optional bit on pin 1, taken from the top bit of the delay. It acts on the first tick of an instruction even if that instruction waits, so `wait 1, 1 side 1` releases an I2C clock and waits for the target.
- **2026-12-17 Bidirectional pins** `uio[4:0]` mirror the engine pins. Open drain is a pin setting, not an instruction.
- **2026-12-17 Memories.** Program memory: latches with one clock gate per word. GDS at 50 MHz against flip-flops: cells 100552 -> 72545 um2 (-28 %), slowest corner 95.2 -> 95.1 MHz, reported power 3.08 -> 3.02 mW, no violations. Cost: latches need care in timing (borrowing) and are allowed only in `instructmem.sv` and `clock_gate.sv`. SRAM (IHP macro) is reserved for recording a line: a 256x16 macro is larger than the whole program memory, but denser from about 1000 bits on. DRAM: not available in this process.
- **2026-12-17 Autonomy.** Agents own the loop in `AGENTS.md`. `main` only receives commits with green CI.
- **2026-12-17 PPA limits** (initial, from the first GDS): at least 60 MHz in the slowest corner (measured 95), at most 115000 um2 of cells, 60 % utilization (38.7), 5 mW (3.1). They protect against drift, they are not goals.
- **2026-12-17 Protocol ALU** small and configurable: LUT, 16-bit CRC, run counter. CRC-32 stays in the host.
- **2026-12-17 Bit stuffing in software.** The ALU raises a flag and the program inserts the bit, so the engine needs no stall logic.
- **2026-11-22 Program memory** is writable, 32 x 16 bits, one per engine.
- **2026-11 Architecture.** PIO-style, single-cycle, cycle-exact engine. Every instruction takes 1 + delay clocks.
