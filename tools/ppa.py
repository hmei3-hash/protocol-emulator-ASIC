#!/usr/bin/env python3
"""Power, performance and area: read them, gate them, compare designs.

  ppa.py check METRICS.json        GDS result (LibreLane) against ppa_budget.json; used by CI
  ppa.py estimate [REV ...]        quick synthesis of git revisions (default: working tree and main)

estimate maps to the real cell library in about a minute per revision. Use it to
rank alternatives. It has no wires, clock tree or hold fixes, so the numbers that
count are those of check. clk_bits is the number of flip-flop bits that see every
clock edge: the main part of idle power.
"""
import glob, json, os, re, subprocess, sys, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TOP = 'tt_um_hmei3_protocol_engine'
CACHE = os.path.join(os.path.expanduser('~'), '.cache', 'ihp-pdk')
LIB = 'ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/lib/sg13cmos5l_stdcell_typ_1p20V_25C.lib'

def sh(cmd, cwd=ROOT):
    p = subprocess.run(cmd, cwd=cwd, text=True, capture_output=True)
    if p.returncode: sys.exit(f'{" ".join(cmd)[:200]}\n{p.stdout[-3000:]}{p.stderr[-3000:]}')
    return p.stdout

def check(path):
    m, b = json.load(open(path)), json.load(open(os.path.join(ROOT, 'ppa_budget.json')))
    cfg = re.search(r'"CLOCK_PERIOD":\s*([\d.]+)', open(os.path.join(ROOT, 'src', 'config.json')).read())
    period, slack = float(cfg[1]), m['timing__setup__ws']
    count = lambda *keys: sum(int(m.get(k) or 0) for k in keys)
    got = {'fmax_mhz': 1000 / (period - slack),
           'cell_area_um2': m.get('design__instance__area__stdcell', m['design__instance__area']),
           'utilization_pct': 100 * m['design__instance__utilization'],
           'power_mw': 1000 * m['power__total'],
           'violations': count('timing__setup_vio__count', 'timing__hold_vio__count', 'design__max_slew_violation__count',
                               'design__max_cap_violation__count', 'route__drc_errors', 'antenna__violating__nets', 'design__lvs_error__count')}
    extra = {'hold slack (ns)': m.get('timing__hold__ws'), 'setup slack (ns)': slack, 'clock period (ns)': period,
             'flip-flops': m.get('design__instance__count__class:sequential_cell'), 'hold buffers': m.get('design__instance__count__hold_buffer')}
    # Latches borrow time: slack is 0 while timing is met, so this is then only the target that was met.
    rows, ok = [], True
    for k, v in got.items():
        low = k + '_min' in b; limit = b[k + ('_min' if low else '_max')]
        good = v >= limit if low else v <= limit; ok &= good
        rows.append(f'| {k} | {v:.4g} | {"at least" if low else "at most"} {limit} | {"PASS" if good else "**FAIL**"} |')
    text = '\n'.join(['## PPA of the GDS (slowest corner for speed)', '', '| Metric | Value | Limit | |', '|---|---|---|---|', *rows, '',
                      ', '.join(f'{k} {v:.4g}' for k, v in extra.items() if v is not None), ''])
    print(text)
    print('PPA_JSON ' + json.dumps({**got, **extra}))          # one line that an agent can find in the log
    if got['violations']:                                        # say which pins, the artifacts are hard to reach
        for f in sorted(glob.glob(os.path.join(os.path.dirname(path), '..', '*stapostpnr*', '*', 'checks.rpt'))):
            bad = [l.rstrip() for l in open(f) if 'VIOLATED' in l]
            if bad: print(os.path.basename(os.path.dirname(f)), *bad[:30], sep='\n  ')
    if os.environ.get('GITHUB_STEP_SUMMARY'): open(os.environ['GITHUB_STEP_SUMMARY'], 'a').write(text)
    return ok

def library():
    lib = os.path.join(CACHE, LIB)
    if not os.path.exists(lib):
        sh(['git', 'clone', '-q', '--depth', '1', '--filter=blob:none', '--no-checkout', 'https://github.com/IHP-GmbH/IHP-Open-PDK', CACHE], '/')
        sh(['git', 'sparse-checkout', 'set', '--no-cone', LIB], CACHE); sh(['git', 'checkout', '-q'], CACHE)
    return lib

def estimate(rev):
    with tempfile.TemporaryDirectory(dir=ROOT) as tmp:
        if rev is None: src = os.path.join(ROOT, 'src')
        else:
            tar = subprocess.run(['git', 'archive', rev, 'src'], cwd=ROOT, capture_output=True, check=True).stdout
            subprocess.run(['tar', 'x', '-C', tmp], input=tar, check=True); src = os.path.join(tmp, 'src')
        files = ' '.join(os.path.join(src, f) for f in sorted(os.listdir(src)) if f.endswith('.sv') or f == 'sram_bb.v')
        lib = library()
        open(f'{tmp}/latch.v', 'w').write(''.join(
            f"module \\$_DLATCH_{p}_ (input E, D, output Q); sg13cmos5l_{c} _TECHMAP_REPLACE_ (.D(D), .{g}(E), .Q(Q){x}); endmodule\n"
            for p, c, g, x in (('P', 'dlhq_1', 'GATE', ''), ('N', 'dllrq_1', 'GATE_N', ", .RESET_B(1'b1)"))))
        log = sh(['yosys', '-p', f'read_verilog -sv {files}; synth -flatten -top {TOP}; tee -o {tmp}/g.txt stat; '
                  f'dfflibmap -liberty {lib}; techmap -map {tmp}/latch.v; abc -liberty {lib} -script +strash;dch,-f;map,-B,0.9;topo;buffer,-c;upsize,-D,20000;dnsize,-D,20000;stime,-p; opt_clean; tee -o {tmp}/s.txt stat -liberty {lib}'])
        stat = open(f'{tmp}/s.txt').read()
        area = float(re.search(r'Chip area for (?:top )?module.*?: ([\d.]+)', stat)[1]) + 236.8 * 118.78 * ('sram_bb.v' in files)   # the macro
        ff = sum(int(n) for n in re.findall(r'sg13cmos5l_s?dfr\w+\s+(\d+)', stat) or [0]) or sum(int(a) for a in re.findall(r'(\d+)\s+[\d.]+\s+sg13cmos5l_s?dfr', stat))
        latch = sum(int(n) for n in re.findall(r'sg13cmos5l_dl\w+\s+(\d+)', stat) or [0])
        d = re.findall(r'Delay\s*=\s*([\d.]+)\s*ps', log)
    return area, ff, latch, float(d[-1]) / 1000 if d else float('nan')

if __name__ == '__main__':
    if len(sys.argv) == 3 and sys.argv[1] == 'check': sys.exit(0 if check(sys.argv[2]) else 1)
    if len(sys.argv) < 2 or sys.argv[1] != 'estimate': sys.exit(__doc__)
    base = None
    print('| Design | Cell area (um2) | vs first | clk_bits | latches | Logic path (ns) |\n|---|---|---|---|---|---|')
    for rev in sys.argv[2:] or ['main', None]:
        area, ff, latch, d = estimate(rev); base = base or area
        print(f'| {rev or "working tree"} | {area:.0f} | {100 * area / base - 100:+.1f} % | {ff} | {latch} | {d:.2f} |', flush=True)
