#!/usr/bin/env python3
"""Draws circuit diagrams from the RTL with Yosys, netlistsvg and ELK.

  npm install -g netlistsvg elkjs@0.12
  python tools/schematic.py [output folder, default: schematics]

Writes whole_chip.svg (everything connected, one box per module), one SVG per
module, and index.html with all of them. Nothing is drawn by
hand: change src/*.sv, run it again. instructmem and control are left out, they
are one big mux and one big lookup table.
"""
import glob, json, os, re, shutil, subprocess, sys, tempfile

TOP = 'tt_um_hmei3_protocol_engine'
MODULES = [TOP, 'engine', 'protocol_alu', 'delay_counter', 'fifo', 'host_loader', 'recorder']
# Boxes of the whole-chip diagram: instance path -> (title, colour)
PARTS = {'u_host': ('host_loader', '#5fb3ff')}
for _e in (0, 1):
    _p = f'eng[{_e}].u_engine'
    PARTS |= {'u_rec': ('recorder', '#9fd356'), 'u_rec.u_mem': ('SRAM 256 x 16', '#4fd6cf')}
    PARTS |= {_p: (f'engine {_e}', '#e6e3da'), _p + '.u_alu': ('protocol_alu', '#ff8a5c'), _p + '.u_dly': ('delay_counter', '#c59bff'),
              _p + '.u_txf': ('TX FIFO', '#7ddc8a'), _p + '.u_rxf': ('RX FIFO', '#f2d04b'),
              _p + '.u_ctrl': ('control', '#ff7fb8'), _p + '.u_imem': ('instructmem', '#4fd6cf')}
GROUND, INK = '#101214', '#e6e3da'
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

def run(cmd):
    p = subprocess.run(cmd, cwd=ROOT, text=True, capture_output=True)
    if p.returncode: sys.exit(f'{cmd[0]} failed:\n{p.stdout[-2000:]}{p.stderr[-2000:]}')

def whole_chip(src, svg):
    with tempfile.TemporaryDirectory(dir=os.path.dirname(svg)) as tmp:
        flat, parts = os.path.join(tmp, 'flat.json'), os.path.join(tmp, 'parts.json')
        json.dump(PARTS, open(parts, 'w'))
        run(['yosys', '-q', '-p', f'read_verilog -sv {src}; hierarchy -top {TOP}; proc; '
             'setattr -mod -set keep_hierarchy 1 control *instructmem*; '
             f'flatten; opt_expr; opt_clean; opt_merge; opt_clean; setattr -unset src; write_json {os.path.relpath(flat, ROOT)}'])
        npm = subprocess.run([shutil.which('npm'), 'root', '-g'], text=True, capture_output=True).stdout.strip()
        run(['node', os.path.join(ROOT, 'tools', 'whole_chip.js'), flat, TOP, parts, svg, os.path.dirname(npm)])

SCRIPT = '''<script>{
const v=document.querySelector('.view'),g=v.querySelector('svg'),W=+g.getAttribute('width');let k,x,y,p={};
const draw=()=>g.style.transform=`translate(${x}px,${y}px) scale(${k})`,fit=()=>{k=v.clientWidth/W;x=y=0;draw()};
const zoom=(f,a,b)=>{f=Math.min(3,Math.max(.03,k*f))/k;x=a-(a-x)*f;y=b-(b-y)*f;k*=f;draw()};
v.onwheel=e=>{e.preventDefault();const r=v.getBoundingClientRect();zoom(Math.exp(-e.deltaY*.0015),e.clientX-r.left,e.clientY-r.top)};
v.onpointerdown=e=>{v.setPointerCapture(e.pointerId);p[e.pointerId]=[e.clientX,e.clientY]};
v.onpointermove=e=>{const o=p[e.pointerId];if(!o)return;x+=e.clientX-o[0];y+=e.clientY-o[1];p[e.pointerId]=[e.clientX,e.clientY];draw()};
v.onpointerup=v.onpointercancel=e=>delete p[e.pointerId];
document.querySelectorAll('button').forEach(b=>b.onclick=()=>+b.dataset.z?zoom(+b.dataset.z,v.clientWidth/2,v.clientHeight/2):fit());fit()}</script>'''

def main(out):
    netlistsvg = shutil.which('netlistsvg') or sys.exit('netlistsvg not found: npm install -g netlistsvg')
    os.makedirs(out, exist_ok=True)
    src = ' '.join(os.path.relpath(f, ROOT).replace(os.sep, '/') for f in sorted([*glob.glob(os.path.join(ROOT, 'src', '*.sv')), os.path.join(ROOT, 'src', 'sram_bb.v')]))
    page = []
    for m in MODULES:
        js = os.path.join(out, m + '.json')
        run(['yosys', '-q', '-p', f'read_verilog -sv {src}; hierarchy -top {m}; proc; opt_expr; opt_clean; '
             f'opt_merge; opt_clean; setattr -unset src; write_json {os.path.relpath(js, ROOT)}'])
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
    whole = os.path.join(out, 'whole_chip.svg')
    whole_chip(src, whole); print(whole)
    nav = '<a href="#whole_chip">whole chip</a>' + ''.join(f'<a href="#{m}">{m}</a>' for m, *_ in page)
    body = ('<section id="whole_chip"><h2>whole chip</h2><button data-z="1.5">+</button><button data-z=".67">-</button>'
            '<button data-z="0">Fit</button>Scroll to zoom, drag to move. Clock and reset are not drawn. Filled boxes are registers.'
            f'<div class="view">{open(whole, encoding="utf-8").read()}</div></section>')
    body += ''.join(f'<section id="{m}"><h2>{m}</h2><div style="width:max(100%,{w:.0f}px)">{s}</div></section>' for m, s, w in page)
    open(os.path.join(out, 'index.html'), 'w', encoding='utf-8').write(
        '<!DOCTYPE html><meta charset="utf-8"><title>Schematics</title><meta name="viewport" content="width=device-width">'
        '<style>body{margin:0;font:16px sans-serif;background:'+GROUND+';color:'+INK+'}nav{position:sticky;top:0;background:#23272b;padding:10px 16px;display:flex;gap:18px;overflow:auto}'
        f'nav a{{color:#fff}}section{{padding:16px;overflow:auto;scroll-margin-top:44px}}svg{{display:block}}.view{{height:80vh;overflow:hidden;cursor:grab;border:1px solid #444;margin-top:10px;touch-action:none}}.view svg{{transform-origin:0 0}}'
        f'button{{background:#23272b;color:inherit;border:1px solid #666;padding:8px 16px;font-size:16px;margin-right:8px}}</style><nav>{nav}</nav>{body}{SCRIPT}')

if __name__ == '__main__':
    main(os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else 'schematics'))
