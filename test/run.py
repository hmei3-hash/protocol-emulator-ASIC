#!/usr/bin/env python3
"""Runs the tests with open-source tools, locally and in CI.

  python run.py sim [--seeds N] [--first S]   all testbenches on the RTL
  python run.py asm                           assembler checks, programs up to date
  python run.py lint                          Verilator
  python run.py netlist                       Yosys synthesis, chip tests on the result
  python run.py mutate                        inject bugs, the tests must catch them
  python run.py gl                            chip tests on gate_level_netlist.v (Tiny Tapeout)

Needs iverilog; lint needs verilator; netlist needs yosys.
"""
import argparse, concurrent.futures as cf, glob, os, re, shutil, subprocess, sys, tempfile

TEST = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(TEST)
TOP = 'tt_um_hmei3_protocol_engine'
CHIP = ['top_tb', 'proto_tb']                     # use the chip pins only
ALL = ['fifo_tb', 'engine_tb'] + CHIP

def sh(cmd, cwd=TEST, timeout=1500):
    p = subprocess.run(cmd, cwd=cwd, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout)
    return p.returncode, p.stdout

def rtl(root=ROOT):
    return sorted(glob.glob(os.path.join(root, 'src', '*.sv')))

def simulate(tb, design, cwd=TEST, seed=0, defines=()):
    """Returns (passed, log). A crash, a hang or a missing PASS line is a failure."""
    with tempfile.TemporaryDirectory() as tmp:
        out = os.path.join(tmp, 'sim.vvp')
        code, log = sh(['iverilog', '-g2012', '-s', tb, '-o', out, *defines, *design, f'{tb}.sv'], cwd)
        if code: return False, log
        try: code, log = sh(['vvp', out, f'+seed={seed}'], cwd)
        except subprocess.TimeoutExpired: return False, 'timeout'
    return code == 0 and bool(re.search(rf'^PASS {tb}', log, re.M)) and 'FAIL' not in log, log

def report(name, ok, log=''):
    print(f'{"PASS" if ok else "FAIL"}  {name}', flush=True)
    if not ok: print('\n'.join(log.splitlines()[-40:]), flush=True)
    return ok

def pool(jobs):
    with cf.ThreadPoolExecutor(os.cpu_count()) as ex:
        return [report(n, *f.result()) for n, f in [(n, ex.submit(*j)) for n, *j in jobs]]

def cmd_sim(a):
    return all(pool([(f'{tb} seed {s}', simulate, tb, rtl(), TEST, s)
                     for s in range(a.first, a.first + a.seeds) for tb in ALL]))

def cmd_asm(a):
    sys.path.insert(0, ROOT)
    import asm
    ok = True
    for p in sorted(glob.glob(os.path.join(ROOT, 'programs', '*.asm'))):
        want = asm.listing(*asm.assemble(open(p).read()), os.path.basename(p))
        ok &= report(os.path.basename(p), open(p[:-4] + '.mem').read() == want, 'the .mem file is out of date: run asm.py')
    for src, why in [('set pins, 32', 'value too large'), ('jmp nowhere', 'unknown label'), ('foo', 'unknown instruction'),
                     ('nop [32]', 'delay too large'), ('in 5', 'pin does not exist'), ('out pins, 9', 'too many bits'),
                     ('a: nop\na: nop', 'label defined twice'), ('in 0 skip drop', 'skip with drop'), ('nop\n' * 33, 'program too long')]:
        try: asm.assemble(src); bad = False
        except ValueError: bad = True
        ok &= report(f'rejects: {why}', bad, src)
    return ok

def cmd_lint(a):
    code, log = sh(['verilator', '--lint-only', '-Wall', '-Wno-DECLFILENAME', '-Wno-TIMESCALEMOD', '--top-module', TOP, *rtl()])
    return report('verilator lint', code == 0, log)

def cmd_netlist(a):
    with tempfile.TemporaryDirectory() as tmp:
        net = os.path.join(tmp, 'net.v')
        files = ' '.join(os.path.relpath(f, ROOT) for f in rtl())
        code, log = sh(['yosys', '-p', f'read_verilog -sv {files}; synth -flatten -top {TOP}; check -assert; '
                        f'select -assert-none t:$_DLATCH*; stat; write_verilog -noattr {net}'], ROOT)
        if not report('yosys synthesis, no latches', code == 0, log): return False
        print('\n'.join(l for l in log[log.rfind('Printing statistics'):].splitlines() if re.search(r'cells|DFF', l)))
        return all(pool([(f'{tb} on the netlist', simulate, tb, [net]) for tb in CHIP]))

def cmd_gl(a):
    """Called by the Tiny Tapeout action through the Makefile. Writes results.xml."""
    lib = os.path.join(os.environ['PDK_ROOT'], os.environ['PDK'], 'libs.ref')
    cell = os.environ['PDK'].removeprefix('ihp-')
    cells = [f for pat in (f'{cell}_udp.v', f'{cell}_stdcell.v') for f in glob.glob(os.path.join(lib, f'{cell}_stdcell', 'verilog', pat))]
    res = [(tb, *simulate(tb, [*cells, 'gate_level_netlist.v'], defines=['-DGL_TEST', '-DFUNCTIONAL', '-DSIM'])) for tb in CHIP]
    with open(os.path.join(TEST, 'results.xml'), 'w') as f:
        f.write('<testsuites><testsuite name="gate_level">')
        for tb, ok, _ in res: f.write(f'<testcase name="{tb}" classname="gl">{"" if ok else "<failure/>"}</testcase>')
        f.write('</testsuite></testsuites>\n')
    return all([report(f'{tb} gate level', ok, log) for tb, ok, log in res])

# (file, original, replacement, what it breaks). Every one must be caught.
A, E, H, F, C = 'protocol_alu.sv', 'engine.sv', 'host_loader.sv', 'fifo.sv', 'control.sv'
MUTANTS = [
    (A, "tx & (tx_src == 2'b01 | tx_src == 2'b10)", "tx & (tx_src == 2'b01)", 'inverted CRC bit does not shift the CRC'),
    (A, '(rx & ~rx_skip)', 'rx', 'stuffed bit enters the CRC'),
    (A, 'default: tx_bit = ~last_bit', 'default: tx_bit = last_bit', 'stuff bit not inverted'),
    (A, "{1'b1, pin_now, last_bit}", "{1'b0, pin_now, last_bit}", 'half-bit ignores the phase'),
    (A, 'rx ? rx_dec : tx_bit;        //', 'rx ? rx_bit : tx_bit;        //', 'inversion reaches the run counter (a bug we really had)'),
    (A, 'if (rx) last_level <= in_level', 'if (rx & track) last_level <= in_level', 'line level follows tracked bits only'),
    (E, '(is_wait & (in_level != sub[0]))', '(is_wait & (in_level == sub[0]))', 'WAIT polarity'),
    (E, "3'd3:    in_level = pins_in[3]", "3'd3:    in_level = pins_in[2]", 'wrong input pin'),
    (E, "WRAP_TOP    = {AW{1'b1}}", "WRAP_TOP    = 5'd1", 'program wraps at 1 (a bug we really had)'),
    (E, 'assign core_rst = rst | soft_rst', 'assign core_rst = rst', 'soft reset does nothing'),
    (C, 'x_we   = (sub == 3\'d1);', 'x_we   = (sub <= 3\'d1);', 'plain JMP decrements X'),
    ('delay_counter.sv', '(run & ~dcnt_zero)', '(~dcnt_zero)', 'delay runs while paused'),
    (F, 'push & ~full', 'push', 'push while full overwrites data'),
    (F, 'if (push & full) overflow', 'if (push & full & pop) overflow', 'overflow flag missed'),
    (H, 'commit & (addr == 8\'h01) & rx_shown', 'commit & rx_shown', 'any frame removes an RX byte'),
    (H, 'commit & (addr == 8\'h01) & rx_shown', 'commit & (addr == 8\'h01)', 'removes a byte the host never saw'),
    (H, "(addr[7:5] == 3'b001)", 'addr[5]', 'loose program address decoding'),
    (H, "commit & (addr == 8'h00)", "commit & (addr[6:0] == 7'h00)", 'loose TX address decoding'),
    (H, 'if (!selected) begin\n                nbits', "if (1'b0) begin\n                nbits", 'aborted frame not discarded'),
]

def mutant(m):
    f, old, new, what = m
    with tempfile.TemporaryDirectory() as tmp:
        for d in ('src', 'test', 'programs'): shutil.copytree(os.path.join(ROOT, d), os.path.join(tmp, d), ignore=shutil.ignore_patterns('work', 'transcript'))
        p = os.path.join(tmp, 'src', f); s = open(p).read()
        if s.count(old) != 1: return False, f'{f}: {old!r} found {s.count(old)} times, update MUTANTS'
        open(p, 'w').write(s.replace(old, new))
        for tb in ALL:
            if not simulate(tb, rtl(tmp), os.path.join(tmp, 'test'))[0]: return True, tb
    return False, 'no testbench noticed'

def cmd_mutate(a):
    return all(pool([(f'caught: {m[3]}', mutant, m) for m in MUTANTS]))

if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument('cmd', choices=['sim', 'asm', 'lint', 'netlist', 'mutate', 'gl'])
    p.add_argument('--seeds', type=int, default=1); p.add_argument('--first', type=int, default=0)
    a = p.parse_args()
    sys.exit(0 if globals()['cmd_' + a.cmd](a) else 1)
