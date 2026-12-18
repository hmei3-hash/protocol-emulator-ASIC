# Handoff: state of the project on 2026-12-17

For a new Claude session (or another person) taking over. Read this, then `AGENTS.md` (the working rules), `DECISIONS.md` (what was decided and why), `README.md`.

## The project
Entry to Jane Street's protocol emulator ASIC competition: https://blog.janestreet.com/protocol-emulator-asic-competition/
Tiny Tapeout, IHP 130 nm (SG13CMOS5L). Deadline **18 January 2027, 23:59 AoE**. The submission form is not online yet ("We'll add a final submission form to this page closer to the deadline!"). Hongyi signed up already; he submits himself.

The architect is Hongyi (GitHub `hmei3-hash`). He writes in Chinese (simplified) and wants short, plain answers with numbers from tools, not opinions. He wants the agent to work on its own and to ask only architecture-level questions (external behaviour, limits in `ppa_budget.json`, trade-offs, dropped features, a blocker after two honest attempts), collected in one decision report with options, measured numbers and a recommendation.

## State of `main`
Complete and green: RTL, tests, GDS + precheck + gate-level tests (**8x4 tiles**), ISA doc `docs/isa.md`, assembler `asm.py` (+ `-c` for C arrays), 23 programs, C host driver `host/`, write-up `docs/writeup.md` (Hongyi confirmed the AI-use section), datasheet `docs/datasheet.pdf` (Rev 0.9, numbers of the 8x4 GDS), Apache-2.0 license, public repo.
Last GDS (886f68b, 8x4, design repair after global routing): 166177 um2 cells, 16 % utilization, 62.5 MHz met in the slowest corner, 8.9 mW, 0 violations, 51 hold buffers.

RTL is frozen for new protocols (DECISIONS.md). Change RTL only with a measured reason and Hongyi's approval if external behaviour changes.

## Open work, in order
1. Not done, optional: run the C driver on a real RP2350; check the demo-board pin mapping of the host SPI (`ui_in[7:5]`, `uo_out[7]`).
2. The `clkbuf_0_clk_regs/X 8 16` lines in the checks report are a fanout note that is not counted as a violation.
3. After any new final GDS: update numbers in `docs/writeup.md` ("Final layout" line), `DECISIONS.md`, and rebuild the datasheet: `python tools/datasheet.py AREA UTIL FF POWER TILES "DIE"` (now `"166 177" 16 1884 8.9 8x4 "1724.16 x 710.64"`). Values come from the `PPA_JSON` line of the gds run.
4. Branch `b/sram-reg` (not landed, not needed now): a register after the SRAM output that reads two entries ahead, so play still takes one entry per clock. RTL sims (3 seeds), formal, lint and the recorder mutants pass. Use it only if the SRAM output wire fails its load limit again.

## How to work here
- Start: `python tools/land.py status`. Verify: `python test/run.py verify` (~16 min, writes `reports/verify.md`). Merge only with `python tools/land.py` (pushes, waits for all CI runs of the commit, fast-forwards `main`). One task per branch.
- `land.py` reuses a green gds run of an earlier commit of the branch if no design file changed since; the GitHub token of Claude sessions cannot start workflows by hand (403), so a commit must touch `src/`, `test/`, `programs/`, `info.yaml`, `ppa_budget.json` or `tools/ppa.py` to get a gds run.
- GDS logs: `gh api repos/hmei3-hash/protocol-emulator-ASIC/actions/jobs/<job id>/logs | grep PPA_JSON` (job id from `gh run view <run> --json jobs`). `gh run view --log` works only after the whole run ends.
- Tools: Icarus Verilog 12, Verilator (lint only), Yosys 0.33 + `yowasp-yosys` 0.72, yosys-smtbmc + z3, gcc, WeasyPrint (datasheet). The IHP library for `tools/ppa.py estimate` is downloaded by `ppa.library()`.
- Every mistake becomes a check (see the table in `AGENTS.md`). Never weaken a test to pass it.
- Never commit UW coursework (Hongyi's Lab3 CPU). Describe AI use honestly in the write-up.
- Hongyi's local copy: `C:\JaneStreet_Reprogrammable_Protocals_emulator\rtl`, updated with `git pull --ff-only`.

## Log
Newest last. Claim a task here before starting; log the result with numbers.
- 2026-12-18 B: tiles 8x4. GDS of chip/8x4 (886f68b) green: 0 violations, precheck and gate-level green. Landed on main; write-up, DECISIONS.md and datasheet updated to the 8x4 numbers. Fallback `b/sram-reg` pushed, not landed.
