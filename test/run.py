#!/usr/bin/env python3
"""Runs the checks with open-source tools, locally and in CI.

  python run.py verify                        everything below except gl, with a report
  python run.py sim [--seeds N] [--first S]   all testbenches on the RTL
  python run.py asm                           assembler checks, programs up to date
  python run.py lint                          Verilator
  python run.py rules                         project rules learned from past mistakes
  python run.py formal                        proofs in formal/, for all time (induction)
  python run.py netlist                       Yosys synthesis, chip tests on the result
  python run.py mutate                        inject bugs, the tests must catch them
  python run.py gl                            chip tests on gate_level_netlist.v (Tiny Tapeout)

Needs iverilog; lint needs verilator; netlist needs yosys; formal needs yosys and z3
(pip install z3-solver). verify writes reports/verify.md: that file is the evidence.
"""
import argparse, concurrent.futures as cf, glob, os, re, shutil, subprocess, sys, tempfile, time

TEST = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(TEST)
TOP = 'tt_um_hmei3_protocol_engine'
CHIP = ['top_tb', 'proto_tb', 'bus_tb', 'duo_tb', 'rec_tb', 'ext_tb', 'host_tb']                     # use the chip pins only
LATCHES = 1088                # intended ones; any other is a coding mistake
ALL = ['fifo_tb', 'engine_tb', 'recorder_tb'] + CHIP

def sh(cmd, cwd=TEST, timeout=1500):
    p = subprocess.run(cmd, cwd=cwd, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout)
    return p.returncode, p.stdout

def rtl(root=ROOT):
    return sorted(glob.glob(os.path.join(root, 'src', '*.sv')))

SRAM = ['sram_model/RM_IHPSG13_1P_256x16_c2_bm_bist.v', 'sram_model/RM_IHPSG13_1P_core_behavioral_bm_bist.v']   # below test/

def simulate(tb, design, cwd=TEST, seed=0, defines=(), limit=900):
    """Returns (passed, log). A crash, a hang or a missing PASS line is a failure."""
    with tempfile.TemporaryDirectory() as tmp:
        out = os.path.join(tmp, 'sim.vvp')
        code, log = sh(['iverilog', '-g2012', '-DSIM', '-DFUNCTIONAL', '-s', tb, '-o', out, *defines, *design, *SRAM, f'{tb}.sv'], cwd)
        if code: return False, log
        try: code, log = sh(['vvp', out, f'+seed={seed}'], cwd, limit)
        except subprocess.TimeoutExpired: return False, f'no end after {limit} s'
    return code == 0 and bool(re.search(rf'^PASS {tb}', log, re.M)) and 'FAIL' not in log, log

RESULTS = []                                      # (check, ok) for the evidence report

def report(name, ok, log=''):
    RESULTS.append((name, bool(ok)))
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
    code, log = sh(['verilator', '--lint-only', '-Wall', '-Wno-DECLFILENAME', '-Wno-TIMESCALEMOD', '--top-module', TOP, os.path.join(ROOT, 'src', 'sram_bb.v'), *rtl()])
    return report('verilator lint', code == 0, log)

def cmd_rules(a):
    """Each rule stands for a mistake that cost time once. Add one instead of a reminder."""
    ok, files = True, {os.path.basename(f): open(f, encoding='utf-8').read() for f in rtl()}
    code = {f: re.sub(r'//.*', '', s) for f, s in files.items()}
    def rule(what, bad): nonlocal ok; ok &= report(what, not bad, 'found in: ' + ', '.join(map(str, bad)))
    rule("no '1 or '0 as a parameter default (Yosys 0.33 made '1 into 1)",
         [f for f, s in code.items() if re.search(r"parameter[^,;)]*=\s*'[01]\b", s)])
    rule('no return statement in RTL (Yosys 0.33 rejects it)', [f for f, s in code.items() if re.search(r'\breturn\b', s)])
    rule('no packed multi-dimensional signals in RTL (Yosys 0.33 rejects them)', [f for f, s in code.items() if re.search(r'logic\s*\[[^\]]*\]\s*\[', s)])
    rule('no initial block or delay in RTL', [f for f, s in code.items() if re.search(r'\binitial\b|#\s*\d', s)])
    rule('latches only where decided (DECISIONS.md)', [f for f, s in code.items() if 'always_latch' in s and f not in {'clock_gate.sv', 'instructmem.sv'}])
    rule('every clocked block uses posedge clk only', [f for f, s in code.items() for m in re.findall(r'always_ff\s*@\(([^)]*)\)', s) if m.strip() not in ('posedge clk', 'posedge gclk')])
    benches = {t: open(os.path.join(TEST, t + '.sv'), encoding='utf-8').read() for t in ALL}
    rule('no push_back of a 32-bit $urandom into a byte queue (crashes Icarus 12)', [t for t, s in benches.items() if 'push_back($urandom' in s])
    def early(s):                                     # module-level signals used above their declaration
        s = re.sub(r'`include "(.+?)"', lambda m: open(os.path.join(TEST, m[1]), encoding='utf-8').read(), s)
        s = re.sub(r'//.*|"[^"\n]*"', '', s)
        for m in re.finditer(r'^    (?:logic|wire|int|real|event)\b\s*(?:\[[^\]]*\]\s*)?(.+?);', s, re.M):
            for d in re.sub(r'[\[{(][^\]})]*[\]})]', '', m[1]).split(','):
                n = re.match(r'\s*(\w+)', d)[1]          # one-letter names also occur as task arguments
                if len(n) > 1 and re.search(rf'(?<![\w.$\'\\]){n}\b', s[:m.start()]): yield n
    rule('testbench signals are declared before their first use (Icarus 11, used by the gate-level job)', [f'{t}: {n}' for t, s in benches.items() for n in early(s)])
    info, do = open(os.path.join(ROOT, 'info.yaml')).read(), open(os.path.join(TEST, 'runlab.do')).read()
    listed = set(re.findall(r'^\s+- "(\S+\.sv)"', info, re.M))
    rule('info.yaml lists exactly the files in src/', sorted(listed ^ set(files)))
    rule('runlab.do compiles every source and testbench', [f for f in [*files, *(t + '.sv' for t in ALL)] if f'/{f}"' not in do])
    rule('runlab.do sets onfinish on the vsim line (ModelSim rejects it earlier)', re.findall(r'^onfinish.*', do, re.M))
    rule('text files use LF line endings', [f for f in sh(['git', 'ls-files', '--eol'], ROOT)[1].splitlines() if 'w/crlf' in f])
    sys.path.insert(0, ROOT); import asm
    ctl = {n: int(v, 2) for n, v in re.findall(r"OP_(\w+)\s*= 3'b(\d+)", files['control.sv'])}
    use = {'SET': 'set x, 0', 'WAIT': 'wait 0, 0', 'IN': 'in 0', 'OUT': 'out x, 1', 'FIFO': 'pull', 'CHECK': 'check 0', 'JMP': 'jmp 0'}
    doc, bad = open(os.path.join(ROOT, 'docs', 'isa.md'), encoding='utf-8').read(), []
    for names, op, sub in re.findall(r'^\| (`.*?) \| ([01]{3}) \| ([^|]+) \|', doc, re.M):
        forms, subs = re.findall(r'`([^`]+)`', names), sub.split(' / ')
        for i, form in enumerate(forms):
            line = re.sub(r'\b[vpnal]\b', lambda m: '2' if m[0] == 'n' else '1', form)       # any legal operand
            want = 1 if sub.strip() == 'l' else int(subs[min(i, len(subs) - 1)])
            w = asm.encode(line, {})
            if (w >> 13, w >> 5 & 7) != (int(op, 2), want): bad.append(form)
    rule('docs/isa.md gives the encoding that the assembler produces', bad or ([] if doc.count('` | 1') > 15 else ['table not found']))
    if shutil.which('gcc'):                           # the bytes host_tb plays come from the C driver
        with tempfile.TemporaryDirectory() as tmp:
            words, _ = asm.assemble(open(os.path.join(ROOT, 'programs', 'uart_tx.asm')).read())
            open(os.path.join(tmp, 'uart_tx.h'), 'w').write('#include <stdint.h>\nstatic const uint16_t uart_tx[38] = {' + ', '.join(map(str, words)) + '};\n')
            exe = os.path.join(tmp, 'host_check')
            r = subprocess.run(['gcc', '-std=c99', '-Wall', '-Wextra', '-Werror', '-I', tmp, '-o', exe,
                                os.path.join(ROOT, 'host', 'protoemu.c'), os.path.join(ROOT, 'host', 'test', 'host_check.c')], capture_output=True, text=True)
            got = subprocess.run([exe], capture_output=True, text=True).stdout if r.returncode == 0 else r.stderr
        rule('test/host_transfers.hex is what host/protoemu.c sends now (regenerate: see host_tb.sv)',
             [] if got == open(os.path.join(TEST, 'host_transfers.hex')).read() else ['out of date'])
    rule('assembler and decoder agree on every opcode', [n for n in use if asm.encode(use[n], {}) >> 13 != ctl.get(n)] + sorted(set(ctl) - set(use)))
    return ok

def prove(name, root=ROOT):
    with tempfile.TemporaryDirectory(dir=os.path.join(root, 'test')) as tmp:    # some Yosys builds may only write below the current folder
        smt = os.path.join(tmp, 'm.smt2')
        code, log = sh(['yosys', '-q', '-p', f'read_verilog -formal -DFORMAL -sv src/{name}.sv formal/{name}_f.sv; prep -flatten -top {name}_f; '
                        f'async2sync; dffunmap; write_smt2 -wires {os.path.relpath(smt, root)}'], root)
        if code or 'no driver' in log: return False, log
        for args in (['-t', '12'], ['-i', '-t', '10']):   # no violation from reset, then induction
            code, out = sh(['yosys-smtbmc', '-s', 'z3', '--noprogress', *args, smt], timeout=900)
            if code or 'Status: PASSED' not in out: return False, log + out
    return True, ''

def cmd_formal(a):
    names = [os.path.basename(f)[:-5] for f in sorted(glob.glob(os.path.join(ROOT, 'formal', '*_f.sv')))]
    return all(pool([(f'proved: {n}', prove, n) for n in names]))

def cmd_verify(a):
    parts, t0, ok = ['rules', 'asm', 'lint', 'formal', 'sim', 'netlist', 'mutate'], time.time(), True
    rows = []
    for p in parts:
        print(f'--- {p}', flush=True); RESULTS.clear(); t = time.time()
        try: good = bool(globals()['cmd_' + p](a))
        except FileNotFoundError as e: good = report(f'{p}: tool missing', False, str(e))
        bad = [n for n, o in RESULTS if not o]
        rows.append(f'| {p} | {"PASS" if good else "**FAIL**"} | {len(RESULTS) - len(bad)} / {len(RESULTS)} | {time.time() - t:.0f} s | {"; ".join(bad)} |')
        ok &= good
    rev = sh(['git', 'describe', '--always', '--dirty'], ROOT)[1].strip()
    os.makedirs(os.path.join(ROOT, 'reports'), exist_ok=True)
    text = '\n'.join([f'# Verification of {rev}: {"PASS" if ok else "FAIL"}', '', f'Seeds {a.first} to {a.first + a.seeds - 1}. {time.time() - t0:.0f} s.', '',
                      '| Part | Result | Checks | Time | Failed |', '|---|---|---|---|---|', *rows, ''])
    open(os.path.join(ROOT, 'reports', 'verify.md'), 'w').write(text); print(text)
    return ok

def cmd_netlist(a):
    with tempfile.TemporaryDirectory(dir=TEST) as tmp:
        net = os.path.join(tmp, 'net.v')
        files = ' '.join(os.path.relpath(f, ROOT) for f in rtl())
        code, log = sh(['yosys', '-p', f'read_verilog -sv src/sram_bb.v {files}; synth -flatten -top {TOP}; check -assert; '
                        f'select -assert-count {LATCHES} t:$_DLATCH*; stat; write_verilog -noattr {os.path.relpath(net, ROOT)}'], ROOT)
        if not report(f'yosys synthesis, exactly the {LATCHES} intended latches', code == 0, log): return False
        print('\n'.join(l for l in log[log.rfind('Printing statistics'):].splitlines() if re.search(r'cells|DFF', l)))
        return all(pool([(f'{tb} on the netlist', simulate, tb, [net]) for tb in CHIP]))

def cmd_gl(a):
    """Called by the Tiny Tapeout action through the Makefile. Writes results.xml."""
    lib = os.path.join(os.environ['PDK_ROOT'], os.environ['PDK'], 'libs.ref')
    cell = os.environ['PDK'].removeprefix('ihp-')
    cells = [f for pat in (f'{cell}_udp.v', f'{cell}_stdcell.v') for f in glob.glob(os.path.join(lib, f'{cell}_stdcell', 'verilog', pat))]
    res = [(tb, *simulate(tb, [*cells, 'gate_level_netlist.v'], defines=['-DGL_TEST'])) for tb in CHIP]
    with open(os.path.join(TEST, 'results.xml'), 'w') as f:
        f.write('<testsuites><testsuite name="gate_level">')
        for tb, ok, _ in res: f.write(f'<testcase name="{tb}" classname="gl">{"" if ok else "<failure/>"}</testcase>')
        f.write('</testsuite></testsuites>\n')
    return all([report(f'{tb} gate level', ok, log) for tb, ok, log in res])

# (file, original, replacement, what it breaks). Every one must be caught.
A, E, H, F, C, T = 'protocol_alu.sv', 'engine.sv', 'host_loader.sv', 'fifo.sv', 'control.sv', TOP + '.sv'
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
    (E, 'start & cfg_side', 'exec & cfg_side', 'side-set waits for a blocked instruction'),
    (E, '.run       (run & tick)', '.run       (run)', 'delay counts clocks instead of ticks'),
    (E, 'tick ? cfg_div :', 'tick ? cfg_div + 16\'d1 :', 'divider one clock too long'),
    (T, '(od & ~p_uio)', '(od & p_uio)', 'open drain drives the wrong level'),
    (T, '(pp & ~od)', "8'd0", 'push-pull outputs on uio never drive'),
    (T, '(uio_in[4:0] & cfg_pins[e*16 +: 5])', '(uio_in[4:0] & cfg_pins[e*16 +: 5] & cfg_uio[4:0])', 'input from uio only with open drain'),
    ('delay_counter.sv', '(run & ~dcnt_zero)', '(~dcnt_zero)', 'delay runs while paused'),
    (F, 'push & ~full', 'push', 'push while full overwrites data'),
    (F, 'if (push & full) overflow', 'if (push & full & pop) overflow', 'overflow flag missed'),
    (H, 'rx_shown[e] <= rx_valid & ', 'rx_shown[e] <= ', 'removes a byte the host never saw'),
    (H, "(next_addr == {1'b0, 1'(e), 6'h01})", "1'b1", 'any transfer removes an RX byte'),
    (H, 'more ? rx_rnext', "1'b0 ? rx_rnext", 'burst read repeats a byte'),
    (H, "(status[eng_next*16 +: 4] > 4'd1)", "1'b1", 'burst read past the end returns old bytes'),
    (H, 'unit & ~uaddr[7]', 'unit', 'addresses above 0x7F are not ignored'),
    (H, "mine & (reg_a == 6'h00)", "act & (reg_a == 6'h00)", 'TX bytes go to both engines'),
    (H, '(mine | (act & shreg[2]))', 'mine', 'common start does nothing'),
    (H, '(is_byte | addr[5:1]','(~is_byte | addr[5:1]', 'word address does not count up'),
    (H, '            if (!selected) begin\n                nbits', "            if (1'b0) begin\n                nbits", 'aborted transfer not discarded'),
    (T, '(tx_level <= 4\'d4)', '(tx_level <= 4\'d5)', 'ready with room for only 3 bytes'),
    (T, '(rx_level >= 4\'d4)', '(rx_level >= 4\'d3)', 'ready with only 3 received bytes'),
    (T, 'in_sel[2:0] = uio_in[7:5]', 'in_sel[2:0] = uio_in[2:0]', 'high uio inputs not selected'),
    (E, 'else if (is_check & exec & ~check_ok)', 'else if (is_check & ~check_ok)', 'CHECK fails before its time'),
    (E, '& dcnt_zero & ~failed;', '& dcnt_zero;', 'engine goes on after a failed CHECK'),
    (E, "2'd2:    check_ok = ~crc_nz;", "2'd2:    check_ok = 1'b1;", 'CHECK of the CRC always passes'),
    (E, 'check_ok = (in_level == last_level)', 'check_ok = in_level', 'CHECK same looks at the level only'),
    ('recorder.sv', 'cnt <= changed ? 12\'d1', 'cnt <= changed ? 12\'d2', 'recorded time one tick too long'),
    ('recorder.sv', '(changed | quiet)', 'changed', 'quiet end not recorded'),
    ('recorder.sv', '(cnt[11:1] == \'0) & (pos', '(cnt == \'0) & (pos', 'played time one tick too long'),
    ('recorder.sv', "(pos != len) ? head : 16'h0000", 'head', 'shows entries that do not exist'),
    ('recorder.sv', 'if (cmd == 2\'d1) len <= \'0;', 'len <= \'0;', 'playing erases the recording'),
    ('recorder.sv', '(mem_we | step | stale1 | stale2)', '(mem_we | step | stale2)', 'first entry never read'),
    ('recorder.sv', "stale2 ? 2'd1 : 2'd2", "stale2 ? 2'd1 : 2'd1", 'reads only one entry ahead'),
    ('recorder.sv', 'if (step | stale2) head', 'if (step) head', 'entry 0 never reaches the output register'),
    (T, 'cfg_pins[e*16+6] ? play_lines', "1'b0 ? play_lines", 'engines never hear the recorder'),
    (T, ' ^ cfg_pins[e*16+8 +: 5]', '', 'input inversion does nothing'),
    (H, "rec_cmd_we & shreg[2] & cfg_pins[e*16+6]", "rec_cmd_we & cfg_pins[e*16+6]", 'every recorder command restarts the engines'),
]

def mutant(m):
    f, old, new, what = m
    with tempfile.TemporaryDirectory() as tmp:
        for d in ('src', 'test', 'programs', 'formal'): shutil.copytree(os.path.join(ROOT, d), os.path.join(tmp, d), ignore=shutil.ignore_patterns('work', 'transcript'))
        p = os.path.join(tmp, 'src', f); s = open(p).read()
        if s.count(old) != 1: return False, f'{f}: {old!r} found {s.count(old)} times, update MUTANTS'
        open(p, 'w').write(s.replace(old, new))
        if os.path.exists(os.path.join(tmp, 'formal', f'{f[:-3]}_f.sv')) and not prove(f[:-3], tmp)[0]: return True, 'proof'
        for tb in ALL:
            if not simulate(tb, rtl(tmp), os.path.join(tmp, 'test'), limit=180)[0]: return True, tb   # a hang counts
    return False, 'no test and no proof noticed'

def cmd_mutate(a):
    return all(pool([(f'caught: {m[3]}', mutant, m) for m in MUTANTS]))

if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument('cmd', choices=['verify', 'sim', 'asm', 'rules', 'lint', 'formal', 'netlist', 'mutate', 'gl'])
    p.add_argument('--seeds', type=int, default=1); p.add_argument('--first', type=int, default=0)
    a = p.parse_args()
    sys.exit(0 if globals()['cmd_' + a.cmd](a) else 1)
