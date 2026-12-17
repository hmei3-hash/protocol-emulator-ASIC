#!/usr/bin/env python3
"""Draws circuit diagrams from the RTL with Yosys and netlistsvg.

  npm install -g netlistsvg
  python tools/schematic.py [output folder, default: schematics]

Writes one SVG per module and index.html with all of them. Nothing is drawn by
hand: change src/*.sv, run it again. instructmem and control are left out, they
are one big mux and one big lookup table.
"""
import glob, json, os, re, shutil, subprocess, sys

MODULES = ['tt_um_hmei3_protocol_engine', 'engine', 'protocol_alu', 'delay_counter', 'fifo', 'host_loader']
GROUND, INK = '#101214', '#e6e3da'
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

def run(cmd):
    p = subprocess.run(cmd, cwd=ROOT, text=True, capture_output=True)
    if p.returncode: sys.exit(f'{cmd[0]} failed:\n{p.stdout[-2000:]}{p.stderr[-2000:]}')

def main(out):
    netlistsvg = shutil.which('netlistsvg') or sys.exit('netlistsvg not found: npm install -g netlistsvg')
    os.makedirs(out, exist_ok=True)
    src = ' '.join(os.path.relpath(f, ROOT).replace(os.sep, '/') for f in sorted(glob.glob(os.path.join(ROOT, 'src', '*.sv'))))
    page = []
    for m in MODULES:
        js = os.path.join(out, m + '.json')
        run(['yosys', '-q', '-p', f'read_verilog -sv {src}; hierarchy -top {m}; proc; opt_expr; opt_clean; '
             f'opt_merge; opt_clean; setattr -unset src; write_json {js}'])
        d = json.load(open(js)); mod = d['modules'][m]
        named = [(n, set(v['bits'])) for n, v in mod['netnames'].items() if not v.get('hide_name') and '.' not in n]
        for c in mod['cells'].values():
            c['type'] = re.sub(r'^\$paramod.*\\(\w+)$', r'\1', re.sub(r'^\$paramod\\(\w+)\\.*$', r'\1', c['type']))
            if c['type'] == '$dff':                      # label registers with the signal they hold
                q = set(c['connections']['Q'])
                hit = sorted((len(b - q), n) for n, b in named if q <= b)
                if hit:
                    c['type'] = f'reg {hit[0][1]} ({len(q)})'
                    c['connections'] = {{'CLK': 'clk'}.get(k, k): v for k, v in c['connections'].items()}
                    c['port_directions'] = {{'CLK': 'clk'}.get(k, k): v for k, v in c['port_directions'].items()}
        json.dump({'modules': {m: mod}}, open(js, 'w'))
        svg = os.path.join(out, m + '.svg')
        run([netlistsvg, js, '-o', svg]); os.remove(js)
        s = open(svg).read()
        s = re.sub(r'#000(?:000)?\b', INK, s)               # light lines on a dark ground
        s = s.replace('</style>', f'svg{{background:{GROUND}}}</style>', 1)
        open(svg, 'w').write(s)
        w = float(re.search(r'width="([\d.]+)"', s)[1])
        page.append((m, re.sub(r'<\?xml.*?\?>', '', s), w))
        print(svg)
    nav = ''.join(f'<a href="#{m}">{m}</a>' for m, *_ in page)
    body = ''.join(f'<section id="{m}"><h2>{m}</h2><div style="width:max(100%,{w:.0f}px)">{s}</div></section>' for m, s, w in page)
    open(os.path.join(out, 'index.html'), 'w', encoding='utf-8').write(
        '<!DOCTYPE html><meta charset="utf-8"><title>Schematics</title><meta name="viewport" content="width=device-width">'
        '<style>body{margin:0;font:16px sans-serif;background:'+GROUND+';color:'+INK+'}nav{position:sticky;top:0;background:#23272b;padding:10px 16px;display:flex;gap:18px;overflow:auto}'
        f'nav a{{color:#fff}}section{{padding:16px;overflow:auto;scroll-margin-top:44px}}svg{{display:block}}</style><nav>{nav}</nav>{body}')

if __name__ == '__main__':
    main(os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else 'schematics'))
