# Handoff: state of the project on 2026-12-17

For a new Claude session (or another person) taking over. Read this, then `AGENTS.md` (the working rules), `DECISIONS.md` (what was decided and why), `README.md`.

## The project
Entry to Jane Street's protocol emulator ASIC competition: https://blog.janestreet.com/protocol-emulator-asic-competition/
Tiny Tapeout, IHP 130 nm (SG13CMOS5L). Deadline **18 January 2027, 23:59 AoE**. The submission form is not online yet ("We'll add a final submission form to this page closer to the deadline!"). Hongyi signed up already; he submits himself.

The architect is Hongyi (GitHub `hmei3-hash`). He writes in Chinese (simplified) and wants short, plain answers with numbers from tools, not opinions. He wants the agent to work on its own and to ask only architecture-level questions (external behaviour, limits in `ppa_budget.json`, trade-offs, dropped features, a blocker after two honest attempts), collected in one decision report with options, measured numbers and a recommendation.

## State of `main` (2e6d301)
Complete and green: RTL, tests, GDS + precheck + gate-level tests (8x2 tiles), ISA doc `docs/isa.md`, assembler `asm.py` (+ `-c` for C arrays), 23 programs, C host driver `host/`, write-up `docs/writeup.md` (Hongyi confirmed the AI-use section), datasheet `docs/datasheet.pdf` (Rev 0.9, numbers of the 8x2 GDS), Apache-2.0 license, public repo.
Last 8x2 GDS: 167487 um2 cells, 37 % utilization, 62.5 MHz met in the slowest corner, 9.2 mW, 0 violations, 79 hold buffers.

RTL is frozen for new protocols (DECISIONS.md). Change RTL only with a measured reason and Hongyi's approval if external behaviour changes.

## Open work, in order
1. **Tiles 8x4.** The competition page says "Set the tile size in `info.yaml` to 8x4." Branch `chip/8x4` (886f68b) does that and enables `RUN_POST_GRT_DESIGN_REPAIR`. Its GDS run was in progress at handoff: `gh run list --branch chip/8x4`.
   - Background: on 8x4 one wire from the SRAM output (`u_rec.u_mem.sram/A_DOUT[n]`) is 1-12 % over its load limit (0.064 pF) in the fast corner. Repair runs after placement only; routing makes the wire longer. Already tried without success (do not repeat): more cap margin, macro in the middle, density 75 %, 400 um wire limit.
   - If the run is green: `git checkout chip/8x4 && python tools/land.py`, then update numbers (step 3).
   - If it fails: Hongyi chose **option B**: a register after the SRAM output in `src/recorder.sv` / `src/trace_mem.sv`. Warning found later: with 1 clock per tick, playback can then not follow two consecutive entries of 1 tick, because the read takes two clocks. Either prefetch two entries ahead, or tell Hongyi the limit before merging (it changes external behaviour). Alternative: ask asic-competition@janestreet.com whether 8x2 is acceptable.
2. The `clkbuf_0_clk_regs/X 8 16` lines in the checks report are a fanout note that is not counted as a violation.
3. After the final GDS: update numbers in `docs/writeup.md` ("Final layout" line), `DECISIONS.md`, and rebuild the datasheet: `python tools/datasheet.py AREA UTIL FF POWER TILES "DIE"` (e.g. `"167 487" 37 1884 9.2 8x2 "1724.16 x 313.74"`; the 8x4 die is 1724.16 x 710.64). Values come from the `PPA_JSON` line of the gds run.
4. Not done, optional: run the C driver on a real RP2350; check the demo-board pin mapping of the host SPI (`ui_in[7:5]`, `uo_out[7]`).

## How to work here
- Start: `python tools/land.py status`. Verify: `python test/run.py verify` (~16 min, writes `reports/verify.md`). Merge only with `python tools/land.py` (pushes, waits for all CI runs of the commit, fast-forwards `main`). One task per branch.
- `land.py` reuses a green gds run of an earlier commit of the branch if no design file changed since; the GitHub token of Claude sessions cannot start workflows by hand (403), so a commit must touch `src/`, `test/`, `programs/`, `info.yaml`, `ppa_budget.json` or `tools/ppa.py` to get a gds run.
- GDS logs: `gh api repos/hmei3-hash/protocol-emulator-ASIC/actions/jobs/<job id>/logs | grep PPA_JSON` (job id from `gh run view <run> --json jobs`). `gh run view --log` works only after the whole run ends.
- Tools: Icarus Verilog 12, Verilator (lint only), Yosys 0.33 + `yowasp-yosys` 0.72, yosys-smtbmc + z3, gcc, WeasyPrint (datasheet). The IHP library for `tools/ppa.py estimate` is downloaded by `ppa.library()`.
- Every mistake becomes a check (see the table in `AGENTS.md`). Never weaken a test to pass it.
- Never commit UW coursework (Hongyi's Lab3 CPU). Describe AI use honestly in the write-up.
- Hongyi's local copy: `C:\JaneStreet_Reprogrammable_Protocals_emulator\rtl`, updated with `git pull --ff-only`.
