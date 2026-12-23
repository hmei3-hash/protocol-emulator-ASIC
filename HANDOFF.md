# Handoff: state of the project on 2026-12-23

For the Claude session (or person) taking over. This file is meant to be enough to continue without any earlier chat. Read it, then `AGENTS.md` (working rules), `DECISIONS.md` (what was decided and why), `README.md` (design, register map, pins), `docs/isa.md` (instructions).

**In one line:** everything the competition asks for exists on `main` and is green. Nothing is half-finished. What remains is optional polish, a test on real hardware, and the submission by Hongyi.

## 1. The project
Entry to Jane Street's protocol emulator ASIC competition: https://blog.janestreet.com/protocol-emulator-asic-competition/

- Process: IHP 130 nm (SG13CMOS5L) through Tiny Tapeout, 8x4 tiles (the page asks for exactly this size).
- **Deadline: 18 January 2027, 23:59 AoE. Hongyi submits, not the agent.** On 17 December the form was not online yet ("We'll add a final submission form to this page closer to the deadline!"). Look at the page again in January. Hongyi has signed up.
- Judged mainly on flexibility (can it run protocols it was not designed for), then protocols shown, novelty, verification, and a heavily weighted write-up.
- The page names hardware debugging and reverse engineering as uses. Any other use is our own extrapolation and must be labelled so.
- AI use is allowed and must be described in the write-up.

### Working with Hongyi
- The architect, GitHub `hmei3-hash`. Prefers explanations in Chinese; repository and documents are in English.
- Short, concrete answers: result first, numbers from tools, no opinions. Diagrams rather than ASCII art.
- Knows a single-cycle ARM CPU (built one in SystemVerilog) and STM32; new to PIO, FIFOs, USB/CAN and the ASIC flow. Explain through those.
- Ask only architecture-level questions (list in `AGENTS.md`), collected in one report with options, measured numbers and a recommendation. Do the rest without asking.
- Keep usage low: one stage per chat, small edits, no extra prototypes or web searches unless asked. Never save by cutting tests.
- Builds in public on LinkedIn, so every claim must be accurate.
- Uses ModelSim (Intel FPGA Lite 17.0): `do runlab.do` in `test/`.

## 2. State of `main`
Design files are unchanged since `886f68b` (18 December). Later commits touch only documents, `uvm/` and `closure/`.

| Deliverable | Where | State |
|---|---|---|
| RTL | `src/` | done, frozen |
| Tests | `test/`, `formal/`, `uvm/` | green |
| Layout, precheck, gate-level tests | gds run [50233456170](https://github.com/hmei3-hash/protocol-emulator-ASIC/actions/runs/50233456170) | green, 8x4 tiles |
| Instruction set | `docs/isa.md` | done, checked against the assembler by a rule |
| Assembler, 23 programs | `asm.py`, `programs/` | done |
| C host driver | `host/` | done, never run on a board |
| Write-up | `docs/writeup.md` | complete draft, see open work |
| Datasheet | `docs/datasheet.pdf` | Rev 0.9, 8x4 numbers |
| Layout pictures | `docs/layout/` | KLayout renders of the `886f68b` GDS |
| License | Apache-2.0 | done |

**Candidate final layout** (`PPA_JSON` of run 50233456170, commit `886f68b`):

| Metric | Value | Limit in `ppa_budget.json` |
|---|---|---|
| Clock, slowest corner | 62.5 MHz (the target that was met, not the maximum) | at least 60 |
| Cell area | 166177 um2 | at most 190000 |
| Utilization | 16.1 % | at most 60 |
| Power (reported by the tools) | 8.94 mW | at most 10 |
| Violations | 0 | 0 |
| Worst hold slack | 0.086 ns | |
| Flip-flops / hold buffers | 1884 / 51 | |

CI on `main` at `1026f11`: `test` run 51227934517, all 8 jobs green. The nightly runs of 18 to 22 December, each with new random data, are green too. The artifacts of the gds run (GDS in `tt_submission`, `gds_render`, logs) expire on 2027-03-18, after the deadline.

### What the chip is
- Two independent PIO-style engines, single-cycle and cycle-exact: 32 words of 16 bits each, every instruction takes 1 + delay ticks, a tick is 1 to 65536 clocks.
- A Protocol ALU per engine (Hongyi's idea, the intended headline): 8-entry LUT for line codes, CRC up to 16 bits with any polynomial, run counter for bit stuffing.
- A recorder with the IHP 256x16 SRAM macro: stores levels and durations of 4 lines, plays them back to both engines.
- "Record once, guess many": 60 UART settings tried on one recording; `check` halts an engine whose guess is impossible. In simulation 29 of 29 random recordings identified, 15 ms per search at 115200 baud, 80 to 90 ms at 9600.
- The host (RP2350 on the demo board) does bytes and packets, the program does bits. The chip loses its program when deselected: reset, load, run every time.
- Added by programs only after the RTL was frozen: SPI modes 1 to 3, JTAG, SWD, PS/2 both ways. This is the main evidence for flexibility.
- USB-style and CAN-style packets are encodings only. Never call them USB or CAN support.

**RTL is frozen for new protocols** (DECISIONS.md). Change it only for a measured reason, and with Hongyi's approval if external behaviour changes. Any change under `src/` also means a new GDS and new numbers everywhere (section 5).

## 3. What happened from 18 to 23 December
1. **8x4 tiles landed** (`886f68b`). On the larger die the SRAM output wires (`A_DOUT`) were 1 to 12 % over their load limit of 0.064 pF in the fast corner. Tried without success (branch `chip/tiles-8x4`): more capacitance margin, macro in the middle of the die, placement density 75 %, a 400 um wire limit. What worked: `RUN_POST_GRT_DESIGN_REPAIR` (repair after global routing) in `src/config.json`. No RTL change.
2. **Fallback built, not landed:** branch `b/sram-reg` (`388e735`), see section 4.
3. **Documents updated** to the 8x4 numbers (`02a5c86`).
4. **Layout pictures** rendered with KLayout from the CI GDS; now in `docs/layout/` (reduced in size). Filler and decap cells are hidden, which the caption of the full-die picture says. The logic sits at the left because the SRAM is fixed at the bottom left in `src/config.json`, the pins are near it, the placer shortens wires, and the design fills only 16 % of the die. That is expected, not a fault. Do not lower the density for a nicer picture: wires get longer.
5. **`uvm/` and `closure/` added** through [pull request 1](https://github.com/hmei3-hash/protocol-emulator-ASIC/pull/1), merged by Hongyi on 22 December (`1026f11`). They come from a separate work stream, so this is what was found when checking them for this handoff:
   - `uvm/`: UVM environments for `fifo.sv` and the SPI target `host_loader.sv`. Run on 23 December with seed 1: both correct designs pass, **10 of 10 injected bugs caught for the FIFO and 10 of 10 for SPI**, reported functional coverage 100 %.
   - Limits of `uvm/`: it is not part of `run.py verify` or of CI. The FIFO is tested at its default depth of 4, while the chip uses depth 8 (`AW = 3` in `engine.sv`). SPI coverage counts only the kind of address (TX, status, program memory); configuration registers, RX reads and the recorder addresses are not driven. The figure "100 %" refers to these small covergroups, so do not quote it without that.
   - `closure/`: reproduces and repairs the SRAM load and slew faults with OpenROAD-flow-scripts, up to global routing. It uses the SG13**G2** platform, not our CMOS5L flow, spreads the logic on purpose (density 0.18) and places one buffer by hand. It needs Docker. It was **not** run for this handoff and no results are recorded in the repository. It is an experiment, not evidence about the tape-out layout.

## 4. Branches
All work known to this session is pushed; there are no open pull requests or issues. Everything not listed here is fully contained in `main` and is history only.

| Branch | Not in `main` | Meaning |
|---|---|---|
| `b/sram-reg` (`388e735`) | 1 commit | Fallback: a register after the SRAM output that reads two entries ahead, so playback still takes one entry per clock. RTL simulation, formal, lint, recorder mutants pass, and its own gds run [50233521650](https://github.com/hmei3-hash/protocol-emulator-ASIC/actions/runs/50233521650) is green including precheck and gate level: 167716 um2, 9.15 mW, 0 violations, 62 hold buffers. Not needed. Use it only if `A_DOUT` breaks its load limit again; rebase it first |
| `chip/tiles-8x4` (`52370cd`) | 8 commits | The failed 8x4 attempts, with reverts. Keep as a record |
| `exp/imem-latch-hold` (`f7bf321`) | 3 commits | Old experiment at 100 MHz with smaller hold margins; superseded |
| `docs/handoff` (`ada07b6`) | 1 commit | First version of this file; superseded |

A cloud session cannot see Hongyi's local copy (`C:\JaneStreet_Reprogrammable_Protocals_emulator\rtl`). If something there was never pushed, it is not covered here: check with `git status` and `git log origin/main..` before `git pull --ff-only`. The parent folder also holds a `CLAUDE.md` and hand-drawn Phase 0 diagrams that are not in the repository.

## 5. Open work, in order
1. **Write-up polish** (the most heavily weighted part, and the cheapest gain):
   - The AI section still says "Draft for Hongyi to check line by line", although Hongyi confirmed its split ("most RTL by AI"). Remove the line, and the "Draft, 2026-12-17" in the header when it is final.
   - Decide whether to mention `uvm/` and `closure/`. If so, use the measured results and limits of section 3.
   - Put in a layout picture (`docs/layout/layout_full_die.png`). A waveform picture was offered; Hongyi wanted only the layout.
2. **Check the demo-board pin mapping** of the host SPI: `ui_in[5]` SCK, `[6]` MOSI, `[7]` CS_n, `uo_out[7]` MISO. Is it reachable by an RP2350 hardware SPI, or does it need PIO or bit-banging? This needs only the board's documents. Not checked so far. The pins are external behaviour: if they do not fit, ask Hongyi before changing anything.
3. **Run the C driver on a real RP2350.** Needs hardware. `host/protoemu.c` wants one SPI function (mode 0, MSB first, SCK at most clk / 4, CS low for the whole buffer). Reads over MISO are tested only through the SystemVerilog host.
4. **Optional:** let the UVM FIFO test use depth 8 and run `uvm/` in CI.
5. **Optimization** was planned for after the features. Nobody has asked for a specific gain, and a smaller chip scores nothing. The candidate layout is good enough to submit as it is.
6. **Submission by Hongyi**, before 18 January 2027, 23:59 AoE. Before that: all CI green on the final commit, `python tools/land.py status`, numbers in the documents equal to the last gds run.

After any new final GDS, update the numbers in: `docs/writeup.md` ("Final layout"), `DECISIONS.md`, section 2 of this file, and the datasheet: `python tools/datasheet.py AREA UTIL FF POWER TILES "DIE"`, last built with `"166 177" 16 1884 8.9 8x4 "1724.16 x 710.64"`. The pictures in `docs/layout/` name their commit and would be out of date too.

## 6. How to work here
- Start: `python tools/land.py status`. A red run on `main` comes first.
- Verify: `python test/run.py verify` (about 16 minutes, writes `reports/verify.md`, which is not committed). Parts: `rules asm lint formal sim netlist mutate`; run only what a change needs and let CI do the rest.
- Merge: commit on a branch, `python tools/land.py`. It pushes, waits for every CI run of the commit and fast-forwards `main`. Never push to `main` in another way. If `main` moved, rebase and verify again.
- One task per branch. Claim a task in the Log below before starting if more than one session is active; log the result with numbers.
- `land.py` reuses a green gds run of an earlier commit of the branch if no design file changed since. The GitHub token of Claude sessions could not start workflows by hand (403), so a commit must touch a path in `.github/workflows/gds.yaml` to get a gds run (`src/`, `test/`, `programs/`, `info.yaml`, `ppa_budget.json`, `tools/ppa.py`). A run takes about 20 to 25 minutes. Changes in `docs/`, `uvm/` and `closure/` start no gds run.
- Numbers of a layout: `gh api repos/hmei3-hash/protocol-emulator-ASIC/actions/jobs/<job id>/logs | grep PPA_JSON`, with the job id from `gh api repos/hmei3-hash/protocol-emulator-ASIC/actions/runs/<run>/jobs`. The job is called `gds`. `gh run view --log` works only after the whole run ends.
- Artifacts (the GDS itself) could not be downloaded from the cloud container: its network refuses the storage host. Hongyi downloaded `tt_submission` by hand.
- Tools: Icarus Verilog 12, Verilator 5.020 (lint only), Yosys 0.33 and `yowasp-yosys` 0.72, yosys-smtbmc with z3, gcc, WeasyPrint (datasheet). A fresh cloud container has none of the simulators: `apt-get install iverilog verilator yosys`, `pip install z3-solver`. `tools/ppa.py estimate` downloads the IHP library itself.
- UVM: `uvm/tools/get_verilator.sh` once (Verilator 5.054 without root, 1.6 GB, below `~/.cache/sv-tools`), then `python uvm/run_uvm.py fifo score` and `spi score`. This newer Verilator is separate from the one used for lint.
- Never weaken a test to pass it. Every mistake becomes a check (table in `AGENTS.md`).
- **Never commit UW coursework** (the Lab3 ARM CPU). The repository is public: no personal details either.

## 7. Traps already paid for
**Design and host**
- A soft reset sets the pins to `00001`, so pin 1 pulls an open-drain line low. Turn the drivers off (`0x0C`) first, then stop the engine. Start a receiver on the same bus last.
- Side-set moves pin 1 at the same clock edge as the other pins of that instruction. Data that must change later needs its own instruction.
- The host port has no read/write bit, so an address is either read or written. Reading the recorder status at its command address used to stop the recorder: status is `0x12`, command `0x0F`.
- `0x0C` and `0x0D` belong to the whole chip, not to one engine: loading a second program overwrites the `uio` drivers of the first.
- Inputs pass two flip-flops: a program sees them 2 clocks late.

**Tools**
- Yosys 0.33 turns `'1` as a parameter default into 1. Rules in `run.py` forbid this and other constructs it rejects.
- Verilator 5.020 misses updates after `bus[variable] = value` in a testbench. Use it for lint only.
- Latches borrow time and show exactly 0 setup slack. The resizer setup margins in `src/config.json` must stay 0, or timing repair never ends.
- LibreLane 3.1.0rc1 reports a false short over the SRAM macro, so the IR drop report is off; the reason and the check are in `src/config.json`. LVS and the precheck still test the real layout.
- `clkbuf_0_clk_regs/X 8 16` in the checks report is a fanout note, not a violation.
- The hold uncertainty is 0.05 ns on purpose (`src/constraints.sdc`). A hold failure cannot be cured by a slower clock, so look at the hold slack of every new layout.

**Stories for the write-up**, all in its bug table: the I2C read program that changed SDA and SCL at one edge (only the gate-level test saw it), the inverted CRC bit that reached the run counter (the model had the same bug), too little sampling margin found by nightly random data, and the Yosys parameter default.

## 8. Not known, so do not claim it
- Nothing has run on silicon or on a board. Power is what the tools report.
- The SRAM power connection follows Tiny Tapeout's example, which says it is not proven in silicon. The engines do not depend on the recorder.
- How far above 62.5 MHz the chip could run has not been measured.

## Log
Newest last. Claim a task here before starting; log the result with numbers.
- 2026-12-18 B: tiles 8x4. GDS of chip/8x4 (886f68b) green: 0 violations, precheck and gate-level green. Landed on main; write-up, DECISIONS.md and datasheet updated to the 8x4 numbers. Fallback `b/sram-reg` pushed, not landed.
- 2026-12-21 B: layout pictures rendered from the GDS of 886f68b.
- 2026-12-22: `uvm/` and `closure/` merged by Hongyi (pull request 1, 1026f11). No change to `src/`.
- 2026-12-23 B: checked branches, CI and `uvm/` (10 of 10 and 10 of 10 bugs caught), added `docs/layout/`, rewrote this file. No task is claimed or half-done. **Handed back to A**, on top of main 1026f11.
