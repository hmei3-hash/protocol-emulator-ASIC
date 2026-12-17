# Decisions

Newest first. Only the architect changes a decision. Measured numbers are from the GDS of commit ccc1d56 unless stated.

## Open
- **License.** The competition wants an open-source design. Proposal: Apache-2.0, as in the Tiny Tapeout template.

## Made
- **2026-12-17 Autonomy.** Agents own the loop in `AGENTS.md`. `main` only receives commits with green CI.
- **2026-12-17 PPA limits** (initial, from the first GDS): at least 60 MHz in the slowest corner (measured 95), at most 115000 um2 of cells, 60 % utilization (38.7), 5 mW (3.1). They protect against drift, they are not goals.
- **2026-12-17 Protocol ALU** small and configurable: LUT, 16-bit CRC, run counter. CRC-32 stays in the host.
- **2026-12-17 Bit stuffing in software.** The ALU raises a flag and the program inserts the bit, so the engine needs no stall logic.
- **2026-11-22 Program memory** is a writable register file of 32 x 16 bits.
- **2026-11 Architecture.** PIO-style, single-cycle, cycle-exact engine. Every instruction takes 1 + delay clocks.
