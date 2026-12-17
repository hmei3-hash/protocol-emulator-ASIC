# How agents work in this repository

Protocol emulator ASIC for Jane Street's competition. IHP 130nm CMOS5L, Tiny Tapeout, 8x4 tiles at most. Submission deadline: 18 January 2027. `README.md` describes the design, `DECISIONS.md` what was decided and why.

The human is the architect. The agent owns everything between a decision and a verified result.

## The loop
1. Branch from `main`. One task per branch. Use a git worktree for parallel experiments.
2. Change the RTL together with its test. Extend the reference model in `test/engine_tb.sv` from the specification, not from the RTL: a model copied from the RTL repeats its bugs.
3. `python test/run.py verify`. On failure find the cause, fix it, run it again. Do not weaken a test to pass it.
4. If size or speed may change: `python tools/ppa.py estimate main` and the working tree.
5. Commit, then `python tools/land.py`. It merges only when every CI run of that commit is green, including GDS, precheck, gate-level tests and the PPA limits for design changes.
6. Report: changes, tests run, results, known limits, remaining risks. Paste numbers from the tools, never an opinion.

Start a session with `python tools/land.py status`. A red run on `main` comes before any new work.

## Ask the architect only when
- an instruction, register map, pin or other external behaviour would change;
- requirements conflict or are missing;
- a limit in `ppa_budget.json` would have to change, or a gain in one of power, speed, area costs another;
- a feature must be dropped, or two honest attempts at a blocker failed.

Collect such questions in one decision report: options, measured numbers, a recommendation. Keep working on what does not depend on the answer.

## Every mistake becomes a check
Fixing is half the work. Put the lesson where a machine enforces it:

| Kind of mistake | Where the check goes |
|---|---|
| Pattern in source files | a rule in `cmd_rules`, `test/run.py` |
| A bug that slipped through a test | a better test, and the bug itself in `MUTANTS` |
| Something that must always hold | a proof in `formal/<module>_f.sv` |
| Area, speed or power drifting | `ppa_budget.json` |

## Facts about the tools
- Simulate with Icarus or ModelSim. Verilator 5.020 misses updates after `bus[variable] = value` in a testbench, so it is used for lint only.
- Yosys differs between versions (0.33 locally, newer in CI). Run netlist tests on both if a result looks strange.
- `ppa.py estimate` ranks designs. Only the `gds` workflow gives numbers to quote. Find them with `gh run view <id> --log | grep PPA_JSON`.
- Latch endpoints show exactly 0 setup slack. The resizer margins in `src/config.json` must stay 0, or timing repair never ends. `fmax_mhz` is then the target that was met, not the limit.
- Never commit UW coursework code. Record AI use honestly: the write-up must describe it.
