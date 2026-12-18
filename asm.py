#!/usr/bin/env python3
"""Assembler for the protocol engine.   python asm.py prog.asm [...]

Writes prog.mem next to each source: 38 words for $readmemb. With -c also
prog.h, a C array for host/protoemu.h.
  words 0..31   program       -> host addresses 0x20..0x3F
  words 32..34  ALU config    -> host addresses 0x08, 0x09, 0x0A
  words 35, 36  divider, pins -> host addresses 0x06, 0x07
  word  37      uio drivers   -> host address 0x0C (for the whole chip)

Syntax (one instruction per line, "; comment", "label:", optional "side 0|1",
optional delay "[n]"):
  nop                         set pins|x|y, value
  wait 0|1, pin               out pins|x|y, n
  in pin [flags]              out bit|crc|~crc|stuff [flags]
  pull [rev]                  out half
  push [rev|x]                init
  check 0|1|crc               check same, pin      ; not met: the engine halts
  jmp [x--|y--|bit|stuff|crc|txempty,] label
  flags: lut, track, and for in also: inv, drop, skip
Directives:
  .lut 0xNN   .poly 0xNNNN   .crcinit 0xNNNN   .stuff n [ones]   .org addr
  .div n         n clocks per tick (default 1)
  .side          every instruction needs "side 0|1": level of pin 1. Delay is then 0..15
  .opendrain p.. .pushpull p..   drivers of uio pins 0..7 (uio 5..7 carry engine pins 0..2)
  .inout p..     inputs 0..4 come from uio instead of ui_in   .inhigh   inputs 0..2 from uio 5..7
  .invert p..    inputs to invert   .listen   inputs 0..3 come from the recorder
"""
import re, sys
COND = {'x--': 1, 'y--': 2, 'bit': 3, 'stuff': 4, 'crc': 5, 'txempty': 6}

def assemble(text):
    prog, labels, cfg, pc = {}, {}, {'lut': 0, 'poly': 0, 'crcinit': 0, 'stuff': 0, 'div': 1, 'pins': 0, 'uio': 0}, 0
    for no, raw in enumerate(text.splitlines(), 1):
        line = raw.split(';')[0].strip()
        while m := re.match(r'(\w+):\s*', line):
            if m[1] in labels: raise ValueError(f'line {no}: label {m[1]} defined twice')
            labels[m[1]] = pc; line = line[m.end():]
        if not line: continue
        if line[0] == '.':
            k, *a = line[1:].split()
            if k == 'org': pc = int(a[0], 0)
            elif k == 'stuff': cfg[k] = int(a[0], 0) | (8 if 'ones' in a[1:] else 0)
            elif k == 'side': cfg['pins'] |= 1 << 15
            elif k == 'inhigh': cfg['pins'] |= 1 << 5
            elif k == 'listen': cfg['pins'] |= 1 << 6
            elif k == 'invert':
                for p in a: cfg['pins'] |= 1 << num(p, 0, 4) + 8
            elif k == 'inout':
                for p in a: cfg['pins'] |= 1 << num(p, 0, 4)
            elif k in ('opendrain', 'pushpull'):
                for p in a: cfg['uio'] |= 1 << num(p, 0, 7) + (8 if k == 'pushpull' else 0)
            elif k == 'div': cfg[k] = num(a[0], 1, 65536)
            elif k in cfg and k not in ('pins', 'uio'): cfg[k] = int(a[0], 0)
            else: raise ValueError(f'line {no}: unknown directive .{k}')
            continue
        if pc > 31: raise ValueError(f'line {no}: program is longer than 32 words')
        if pc in prog: raise ValueError(f'line {no}: address {pc} used twice')
        prog[pc] = (no, line); pc += 1

    words, src = [0] * 32, [''] * 32
    for pc, (no, line) in prog.items():
        try: words[pc] = encode(line, labels, cfg['pins'] >> 15)
        except (ValueError, KeyError, IndexError) as e: raise ValueError(f'line {no}: {line!r}: {e}') from None
        src[pc] = line
    return words + [cfg['stuff'] << 8 | cfg['lut'], cfg['poly'], cfg['crcinit'], cfg['div'] - 1, cfg['pins'], cfg['uio']], src

def num(s, lo, hi):
    v = int(s, 0)
    if not lo <= v <= hi: raise ValueError(f'{s} is not in {lo}..{hi}')
    return v

def encode(line, labels, side=0):
    delay = 0
    if m := re.search(r'\[(\w+)\]$', line): delay, line = num(m[1], 0, 15 if side else 31), line[:m.start()].rstrip()
    m = re.search(r'\s+side\s+([01])$', line)
    if bool(m) != bool(side): raise ValueError('"side 0|1" is needed on every instruction after .side, and only then')
    if m: delay, line = delay | int(m[1]) << 4, line[:m.start()]
    op, *a = line.replace(',', ' ').split()
    def flags(rest, allowed):
        bad = set(rest) - set(allowed)
        if bad: raise ValueError(f'unexpected {" ".join(bad)}')
        return ('lut' in rest) << 4 | ('track' in rest) << 3
    def w(o, sub=0, data=0): return o << 13 | delay << 8 | sub << 5 | data
    def only(n):
        if len(a) != n: raise ValueError('wrong number of operands')
    if op == 'nop': only(0); return w(0)
    if op == 'set': only(2); return w(1, {'pins': 0, 'x': 1, 'y': 2}[a[0]], num(a[1], 0, 31))
    if op == 'wait': only(2); return w(2, num(a[0], 0, 1), num(a[1], 0, 4))
    if op == 'in':
        f = a[1:]; d = flags(f, ('lut', 'track', 'inv', 'drop', 'skip'))
        if 'skip' in f and ('inv' in f or 'drop' in f): raise ValueError('skip cannot be combined')
        return w(3, 4 if 'skip' in f else ('drop' in f) << 1 | ('inv' in f), d | num(a[0], 0, 4))
    if op == 'out':
        if a[0] in ('pins', 'x', 'y'):
            only(2); return w(4, {'pins': 0, 'x': 1, 'y': 2}[a[0]], num(a[1], 1, 8) & 7)
        if a[0] == 'half': only(1); return w(4, 6, 16)
        d = flags(a[1:], ('lut', 'track'))
        return w(4, 0, d | 1) if a[0] == 'bit' else w(4, {'crc': 3, '~crc': 4, 'stuff': 5}[a[0]], d)
    if op == 'pull': return w(5, 0, {(): 0, ('rev',): 1}[tuple(a)])
    if op == 'push': return w(5, 1, {(): 0, ('rev',): 1, ('x',): 2}[tuple(a)])
    if op == 'init': only(0); return w(5, 2)
    if op == 'check':
        if a[0] == 'same': only(2); return w(6, 3, num(a[1], 0, 4))
        only(1); return w(6, {'0': 0, '1': 1, 'crc': 2}[a[0]])
    if op == 'jmp':
        c = COND[a.pop(0)] if len(a) == 2 else 0
        only(1); return w(7, c, labels[a[0]] if a[0] in labels else num(a[0], 0, 31))
    raise ValueError('unknown instruction')

def listing(words, src, name):
    out = [f'// Generated by asm.py from {name}. Do not edit.', '// opcode_delay_sub_data']
    for i, v in enumerate(words[:32]):
        b = f'{v:016b}'; out.append(f'{b[:3]}_{b[3:8]}_{b[8:11]}_{b[11:]}   // {i:<3} {src[i]}'.rstrip())
    for v, t in zip(words[32:], ('0x08 stuffing + LUT', '0x09 CRC poly', '0x0A CRC init', '0x06 clocks per tick - 1', '0x07 pins', '0x0C uio drivers')):
        out.append(f'{v:016b}      // {t}')
    return '\n'.join(out) + '\n'

if __name__ == '__main__':
    if len(sys.argv) < 2: sys.exit(__doc__)
    as_c = '-c' in sys.argv                       # also write a C header for host/protoemu.h
    for p in [a for a in sys.argv[1:] if a != '-c']:
        try: words, src = assemble(open(p).read())
        except ValueError as e: sys.exit(f'{p}: {e}')
        base = re.sub(r'\.asm$', '', p)
        open(base + '.mem', 'w').write(listing(words, src, re.split(r'[\\/]', p)[-1]))
        print(f'{base}.mem: {sum(map(bool, src))} instructions')
        if as_c:
            name = re.sub(r'\W', '_', re.split(r'[\\/]', base)[-1])
            body = ',\n'.join('    ' + ', '.join(f'0x{w:04X}' for w in words[i:i+8]) for i in range(0, len(words), 8))
            open(base + '.h', 'w').write(f'// Made by asm.py from {re.split(r"[\\/]", p)[-1]}. Load with pe_load().\n#include <stdint.h>\nstatic const uint16_t {name}[{len(words)}] = {{\n{body}\n}};\n')
