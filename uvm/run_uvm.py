#!/usr/bin/env python3
"""UVM environments for src/fifo.sv and src/host_loader.sv.

  python3 run_uvm.py fifo            the correct design: must pass
  python3 run_uvm.py fifo score      the correct design, then every injected bug
  python3 run_uvm.py fifo bug N      one bug, with the UVM report
  the same with  spi  instead of  fifo
Options: --seed N. First: tools/get_verilator.sh
"""
import argparse, os, re, subprocess, sys, urllib.request, hashlib
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, 'tools'))
from svtools import verilator_env
ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
ap.add_argument('dut', choices=['fifo', 'spi']); ap.add_argument('cmd', nargs='?', default='run', choices=['run', 'score', 'bug'])
ap.add_argument('n', nargs='?', type=int); ap.add_argument('--seed', type=int, default=1)
ap.add_argument('--repo', default=os.path.dirname(HERE), help=argparse.SUPPRESS)
A = ap.parse_args()

FIFO_BUGS = [  # (what is wrong, text in src/fifo.sv, replacement)
 ('push while full overwrites an entry', 'push & ~full;', 'push;'),
 ('pop while empty moves the read pointer', 'pop  & ~empty;', 'pop;'),
 ('overflow is never set', 'overflow <= 1\'b1;', 'overflow <= 1\'b0;'),
 ('overflow is not sticky', 'if (push & full) overflow <= 1\'b1;', 'overflow <= push & full;'),
 ('full one entry early', '(wptr[AW] != rptr[AW]) & (wptr[AW-1:0] == rptr[AW-1:0])', '(level >= DEPTH - 1)'),
 ('push is lost when pop comes in the same cycle', 'push & ~full;', 'push & ~full & ~(pop & ~empty);'),
 ('rnext shows the present entry', 'rptr[AW-1:0] + 1\'b1)', 'rptr[AW-1:0])'),
 ('reset does not clear overflow', "            overflow <= 1'b0;\n", ''),
 ('push while full is accepted when pop comes too', 'push & ~full;', 'push & (~full | pop);'),
 ('one data bit is stuck at 0 in the last entry', 'mem[wptr[AW-1:0]] <= wdata;', "mem[wptr[AW-1:0]] <= (&wptr[AW-1:0]) ? (wdata & 8'hEF) : wdata;"),
]
SPI_BUGS = [
 ('engine bit of the address is ignored', 'eng_u      = uaddr[6] & (N_ENG > 1);', "eng_u      = 1'b0;"),
 ('address does not count up', "addr[4:0] + 5'd1}", 'addr[4:0]}'),
 ('address is one ahead', 'uaddr <= addr;', 'uaddr <= addr_next;'),
 ('FIFO bytes are taken as 16-bit units', "(is_byte ? 4'd7 : 4'd15)", "4'd15"),
 ('a cut-off unit is not dropped', "                nbits     <= '0;\n                have_addr", "                have_addr"),
 ('the last bit of a unit is lost', "word     = {shreg[14:0], mosi_q[1]};", "word     = {shreg[14:0], mosi_q[1] & ~last_bit};"),
 ('status is read from the wrong engine', 'eng_next  = next_addr[6] & (N_ENG > 1);', "eng_next  = ~next_addr[6];"),
 ('a read of the status also pushes a TX byte', "mine & (reg_a == 6'h00);", "mine & (reg_a == 6'h00 || reg_a == 6'h02);"),
 ('instruction memory: only the lower half works', "mine & reg_a[5];", "mine & (reg_a[5:4] == 2'b10);"),
 ('TX address counts up as words do', '(is_byte | addr[5:1]', '((addr[5:0] == 6\'h01) | addr[5:1]'),
]
DUTS = {
 'fifo': dict(file='fifo.sv', module='fifo', bugs=FIFO_BUGS, param='', inputs='clk rst push pop wdata',
              ports='input logic clk, rst, push, pop, input logic [7:0] wdata',
              outs=dict(rdata=8, rnext=8, empty=1, full=1, overflow=1, level=3)),
 'spi': dict(file='host_loader.sv', module='host_loader', bugs=SPI_BUGS, param='#(.N_ENG(2))', inputs='clk rst sck_i mosi_i cs_n_i status',
              ports='input logic clk, rst, sck_i, mosi_i, cs_n_i, input logic [31:0] status',
              tie=".rx_rdata('0), .rx_rnext('0), .rec_data('0), .rec_status('0)",
              outs=dict(miso_o=1, imem_we=2, tx_push=2, imem_waddr=5, imem_wdata=16, tx_wdata=8)),
}
D = DUTS[A.dut]; BUGS = D['bugs']
UVM_URL = 'https://raw.githubusercontent.com/verilator/verilator/v5.054/test_regress/t/uvm/uvm_pkg_all_v2020_3_1_nodpi.svh'
UVM_SHA = '71fcf040208576bf50bd92337cce8d514acf58cc5483448fd096ed009b293011'

def uvm_lib():
    d = os.path.join(HERE, 'lib'); f = os.path.join(d, 'uvm_pkg_all.svh'); os.makedirs(d, exist_ok=True)
    if not os.path.exists(f): urllib.request.urlretrieve(UVM_URL, f)
    if hashlib.sha256(open(f, 'rb').read()).hexdigest() != UVM_SHA: os.remove(f); sys.exit('UVM download is damaged, run again')
    # the single file already holds the macros, so the usual include line finds an empty file
    open(os.path.join(d, 'uvm_macros.svh'), 'w').write('// macros come from uvm_pkg_all.svh\n')
    return f

def dut_file(out):
    """All versions of the design side by side; +bug=N picks one. One compile is enough."""
    m = D['module']; src = open(os.path.join(A.repo, 'src', D['file'])).read(); assert src.count(f'module {m} ') == 1
    parts = [src.replace(f'module {m} ', f'module {m}_v0 ')]
    for i, (_, a, b) in enumerate(BUGS, 1):
        assert src.count(a) == 1, f'{D["file"]} changed, bug {i} no longer fits'
        parts.append(src.replace(a, b).replace(f'module {m} ', f'module {m}_v{i} '))
    n = len(BUGS) + 1; o = D['outs']
    top = [f'module {A.dut}_dut ({D["ports"]}, ' + ', '.join(f'output logic [{w - 1}:0] {p}' for p, w in o.items()) + ');',
           *(f'  logic [{w - 1}:0] {p}_x [{n}];' for p, w in o.items()),
           '  int sel; initial if (!$value$plusargs("bug=%d", sel)) sel = 0;']
    conn = ', '.join([f'.{i}' for i in D['inputs'].split()] + ([D['tie']] if 'tie' in D else []))
    for i in range(n): top.append(f'  {m}_v{i} {D["param"]} u{i} ({conn}, ' + ', '.join(f'.{p}({p}_x[{i}])' for p in o) + ');')
    top += [f'  assign {p} = {p}_x[sel];' for p in o] + ['endmodule']
    p = os.path.join(out, 'dut.sv'); t = '\n'.join(parts + top) + '\n'
    if not os.path.exists(p) or open(p).read() != t: open(p, 'w').write(t)
    return p

def build():
    base = os.path.join(HERE, A.dut)
    out = os.path.join(HERE, 'build', A.dut); os.makedirs(out, exist_ok=True)
    env, vl = verilator_env()
    cmd = [vl, '--binary', '--timing', '-j', '0', '--build-jobs', '4', '-Wno-fatal', '-Wno-lint', '-Wno-style', '--CFLAGS', '-O0',
           '--top-module', 'top', '-Mdir', out + '/obj', '--timescale', '1ns/1ps', f'+incdir+{base}', f'+incdir+{HERE}/lib',
           uvm_lib(), dut_file(out), f'{base}/{A.dut}_if.sv', f'{base}/{A.dut}_pkg.sv', f'{base}/top.sv']
    print('compiling (UVM is large: the first time takes a few minutes)', flush=True)
    r = subprocess.run(cmd, capture_output=True, text=True, env=env)
    if r.returncode:
        e = [l for l in (r.stderr + r.stdout).splitlines() if '%Error' in l or ' error: ' in l]
        sys.exit('\n'.join((e + r.stderr.splitlines()[-12:])[:27]) or r.stderr[-3000:])
    return out + '/obj/Vtop'

def run(exe, bug):
    r = subprocess.run([exe, f'+bug={bug}', f'+verilator+seed+{A.seed}', '+UVM_NO_RELNOTES', '+UVM_MAX_QUIT_COUNT=20'],
                       capture_output=True, text=True, timeout=300, env=verilator_env()[0])  # randomize() with constraints calls z3
    log = r.stdout + r.stderr
    sev = {s: int(m[1]) if (m := re.search(rf'^{s}\s*:\s*(\d+)', log, re.M)) else None for s in ('UVM_ERROR', 'UVM_FATAL')}
    if None in sev.values(): sys.exit('the simulation did not reach the UVM report:\n' + log[-2000:])
    ids = sorted(set(re.findall(r'^UVM_(?:ERROR|FATAL) .*?\[(\w+)\]', log, re.M)))
    return sum(sev.values()), ids, log

exe = build()
errs, ids, log = run(exe, 0 if A.cmd != 'bug' else A.n)
info = [l for l in log.splitlines() if re.search(r'\[(SB|COV)\]', l) and 'UVM_INFO' in l]
if A.cmd == 'bug':
    print(f'bug {A.n}: {BUGS[A.n - 1][0]}'); print(log[-6000:]); sys.exit()
print('\n'.join(re.sub(r'^UVM_INFO.*?\[', '[', l) for l in info))
print(f'correct design: {"PASS" if not errs else f"{errs} errors {ids}"}')
if errs:
    print('\n'.join([l for l in log.splitlines() if re.match(r'UVM_(ERROR|FATAL) [^:]', l)][:3])); sys.exit(1)
if A.cmd == 'score':
    hit = 0
    for i, (what, *_) in enumerate(BUGS, 1):
        e, ids, _ = run(exe, i); hit += bool(e)
        print(f"{'CAUGHT' if e else 'missed'}  {i:2d} {what:52s} {' '.join(ids)}")
    print(f'\nSCORE: {hit} of {len(BUGS)} bugs caught')
