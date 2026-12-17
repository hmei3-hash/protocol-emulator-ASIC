// Draws the flattened netlist as one connected diagram, with every module as a box
// around its own parts. Layout by ELK (elkjs 0.12; the 0.3 inside netlistsvg overlaps boxes).
// Called by schematic.py: node whole_chip.js flat.json top parts.json out.svg folder
// Not drawn: clk, reset, and the mux that applies reset in front of a register.
const fs = require('fs');
const [, , inFile, top, partsFile, outFile, search] = process.argv;
const ELK = require(require.resolve('elkjs', { paths: [search] }));
const PARTS = JSON.parse(fs.readFileSync(partsFile)), TOP = ['top level', '#9aa4ad'];
const mod = JSON.parse(fs.readFileSync(inFile)).modules[top];
const HIDE = new Set(['clk', 'rst', 'CLK', 'SRST']);       // reach every register
const esc = s => String(s).replace(/[&<>"]/g, c => `&#${c.charCodeAt()};`);

const path = n => n.replace('$flatten', '').replace(/\\/g, '');
const room = n => Object.keys(PARTS).filter(k => path(n).startsWith(k + '.')).sort((a, b) => b.length - a.length)[0] || '';
const OPS = { add: '+', sub: '-', eq: '=', ne: '\u2260', logic_not: '=0', reduce_or: '\u22600', reduce_bool: '\u22600', shl: '<<', shr: '>>', shiftx: 'LUT' };
const names = Object.entries(mod.netnames).filter(([, v]) => !v.hide_name);
const konst = b => b.every(x => typeof x === 'string') ? (b.length > 4 ? '0x' + BigInt('0b' + [...b].reverse().join('').replace(/[xz]/g, '0')).toString(16) : [...b].reverse().join('')) : null;

// Reset: D = rst ? value : normal. Connect the normal input and drop the mux if nothing else uses it.
const rstBits = new Set(names.filter(([n]) => /(^|\.)(core_)?rst$/.test(n)).flatMap(([, v]) => v.bits));
const muxOf = {}, users = {};
for (const [n, c] of Object.entries(mod.cells)) for (const [p, b] of Object.entries(c.connections)) {
  if (c.port_directions[p] === 'input') b.forEach(x => { (users[x] ||= new Set()).add(n); });
  else if (c.type === '$mux' && rstBits.has(c.connections.S[0])) b.forEach((x, i) => { muxOf[x] = [n, i]; });
}
for (const [n, c] of Object.entries(mod.cells)) if (c.type === '$dff') c.connections.D = c.connections.D.map(x => {
  if (!muxOf[x]) return x;
  users[x].delete(n); return mod.cells[muxOf[x][0]].connections.A[muxOf[x][1]];
});
for (const [n, c] of Object.entries(mod.cells)) if (c.type === '$mux' && rstBits.has(c.connections.S[0]) && c.connections.Y.every(x => !users[x]?.size)) delete mod.cells[n];

// ---- nodes ----
const rooms = { '': { id: 'root', children: [] } }, info = {}, drive = {}, sinks = [], boxes = [];
const opt = { 'elk.portConstraints': 'FIXED_SIDE' };
for (const k of Object.keys(PARTS)) rooms[k] = { id: 'room:' + k, children: [], layoutOptions: { 'elk.padding': '[top=76,left=24,bottom=24,right=24]' } };
function node(id, where, kind, label, ins, outs) {
  const box = kind === 'box' || kind === 'reg', h = Math.max(box ? 44 : 30, 18 * Math.max(ins.length, outs.length) + (box ? 14 : 8));
  const w = box ? Math.max(70, 8.5 * label.length + 20, kind === 'box' ? 230 : 0) : kind === 'mux' ? 24 : kind === 'pin' ? 12 + 9 * label.length : kind === 'op' ? 38 : 36;
  const ports = [];
  const add = (p, bits, side, out) => {
    const pid = id + '::' + p, c = out ? null : konst(bits);
    ports.push({ id: pid, width: 1, height: 1, layoutOptions: { 'elk.port.side': side }, p, c });
    if (out) bits.forEach(b => { drive[b] = pid; }); else if (!c) sinks.push([pid, bits]);
  };
  ins.forEach(([p, b]) => add(p, b, kind === 'mux' && p === 'S' ? 'SOUTH' : 'WEST', false));
  outs.forEach(([p, b]) => add(p, b, 'EAST', true));
  info[id] = { kind, label, where, color: (PARTS[where] || TOP)[1] };
  rooms[where].children.push({ id, width: w, height: h, ports, layoutOptions: opt });
}
for (const [n, v] of Object.entries(mod.ports)) if (!['clk', 'ena', 'uio_in', 'uio_out', 'uio_oe'].includes(n))
  node('pin:' + n, '', 'pin', n, v.direction === 'output' ? [['A', v.bits]] : [], v.direction === 'input' ? [['Y', v.bits]] : []);
for (const [n, c] of Object.entries(mod.cells)) {
  if (c.type === '$scopeinfo') continue;                   // newer Yosys keeps a marker per flattened module
  const t = c.type.replace(/^\$/, ''), dir = c.port_directions;
  const con = Object.entries(c.connections).filter(([p]) => !HIDE.has(p));
  const ins = con.filter(([p]) => dir[p] === 'input'), outs = con.filter(([p]) => dir[p] === 'output');
  let kind = 'op', label = OPS[t] || t, where = room(n);
  if (/^s?dff/.test(t)) {
    const q = new Set(c.connections.Q);
    const hit = names.map(([m, v]) => [v.bits.filter(b => !q.has(b)).length, m, v.bits]).filter(([, , b]) => [...q].every(x => b.includes(x))).sort((a, b) => a[0] - b[0] || (room(b[1]) === where) - (room(a[1]) === where))[0];
    kind = 'reg'; label = (hit ? hit[1].split('.').pop() : 'reg') + (q.size > 1 ? ` [${q.size}]` : '');
  } else if (t === 'mux' || t === 'pmux') kind = 'mux';
  else if (['and', 'logic_and'].includes(t)) kind = 'and';
  else if (['or', 'logic_or'].includes(t)) kind = 'or';
  else if (t === 'xor') kind = 'xor';
  else if (t === 'not') kind = 'not';
  else if (!c.type.startsWith('$') || t.startsWith('mem')) {
    kind = 'box'; label = t.startsWith('mem') ? 'storage' : path(n).split('.').pop().replace('u_ctrl', 'control').replace('u_imem', 'instructmem');
    if (!t.startsWith('mem')) delete rooms[path(n)];
  }
  if (c.type.startsWith('$paramod') || !c.type.startsWith('$')) { label = (PARTS[path(n)] || [label])[0]; where = path(n).split('.').slice(0, -1).join('.'); kind = 'box'; }
  node(n, where, kind, label, ins, outs);
  if (PARTS[path(n)]) { info[n].color = PARTS[path(n)][1]; delete rooms[path(n)]; }
}
for (const k of Object.keys(rooms)) if (k) (rooms[k.split('.').slice(0, -1).join('.')] || rooms['']).children.push(rooms[k]);
const edges = [];
for (const [pid, bits] of sinks) for (const d of new Set(bits.map(b => drive[b]).filter(Boolean))) {
  // declare each wire in the innermost box that holds both ends: ELK uses its coordinates
  const a = info[d.split('::')[0]].where, b = info[pid.split('::')[0]].where;
  let c = a; while (c && !(b === c || b.startsWith(c + '.'))) c = c.split('.').slice(0, -1).join('.');
  const e = { id: 'e' + edges.length, sources: [d], targets: [pid] };
  edges.push([e, 'room:' + c]); (rooms[c].edges ||= []).push(e);
}
const g = { ...rooms[''], layoutOptions: { 'elk.algorithm': 'layered', 'elk.direction': 'RIGHT', 'elk.hierarchyHandling': 'INCLUDE_CHILDREN', 'elk.edgeRouting': 'ORTHOGONAL', 'elk.layered.spacing.nodeNodeBetweenLayers': '40', 'elk.spacing.nodeNode': '22', 'elk.spacing.edgeEdge': '7', 'elk.spacing.edgeNode': '12', 'elk.layered.spacing.edgeEdgeBetweenLayers': '7', 'elk.layered.unnecessaryBendpoints': 'true' } };

// ---- draw ----
new ELK().layout(g).then(r => {
  const back = [], wires = [], front = [], at = { 'room:': [0, 0] };
  const walk = (n, x, y, depth) => {
    for (const c of n.children || []) {
      const X = x + c.x, Y = y + c.y, w = c.width, h = c.height;
      if (c.id.startsWith('room:')) {
        const [name, col] = PARTS[c.id.slice(5)];
        at[c.id] = [X, Y];
        back.push(`<rect x="${X}" y="${Y}" width="${w}" height="${h}" rx="10" fill="${col}" fill-opacity=".07" stroke="${col}" stroke-width="2.5"/><text x="${X + 16}" y="${Y + 32}" fill="${col}" font-size="24" font-weight="700">${esc(name)}</text>`);
        walk(c, X, Y, depth + 1); continue;
      }
      const { kind, label, color } = info[c.id], s = `fill="#101214" stroke="${color}" stroke-width="1.8"`, m = Y + h / 2;
      const txt = (a, b, t, o = '') => `<text x="${a}" y="${b}" fill="${color}" font-size="13" ${o}>${esc(t)}</text>`, mid = 'text-anchor="middle"';
      const shape = {
        mux: `<path d="M${X} ${Y}L${X + w} ${Y + 8}V${Y + h - 8}L${X} ${Y + h}Z" ${s}/>`,
        and: `<path d="M${X} ${Y}H${X + w / 2}A${w / 2} ${h / 2} 0 0 1 ${X + w / 2} ${Y + h}H${X}Z" ${s}/>`,
        or: `<path d="M${X} ${Y}Q${X + w * .75} ${Y} ${X + w} ${m}Q${X + w * .75} ${Y + h} ${X} ${Y + h}Q${X + w * .3} ${m} ${X} ${Y}Z" ${s}/>`,
        not: `<path d="M${X} ${Y + 3}L${X + w - 7} ${m}L${X} ${Y + h - 3}Z" ${s}/><circle cx="${X + w - 3.5}" cy="${m}" r="3.5" ${s}/>`,
        op: `<rect x="${X}" y="${Y}" width="${w}" height="${h}" rx="${Math.min(w, h) / 2}" ${s}/>` + txt(X + w / 2, m + 5, label, mid + ' font-weight="700"'),
        pin: `<path d="M${X} ${Y}H${X + w - 9}L${X + w} ${m}L${X + w - 9} ${Y + h}H${X}Z" fill="#23272b" stroke="#fff" stroke-width="1.8"/>` + `<text x="${X + 6}" y="${m + 5}" fill="#fff" font-size="14" font-weight="700">${esc(label)}</text>`,
      };
      shape.xor = shape.or + `<path d="M${X - 5} ${Y}Q${X + w * .3 - 5} ${m} ${X - 5} ${Y + h}" fill="none" stroke="${color}" stroke-width="1.8"/>`;
      shape.reg = `<rect x="${X}" y="${Y}" width="${w}" height="${h}" fill="${color}" fill-opacity=".28" stroke="${color}" stroke-width="2.4"/>` + txt(X + w / 2, m + 5, label, mid + ' font-weight="700"');
      shape.box = `<rect x="${X}" y="${Y}" width="${w}" height="${h}" ${s}/>` + `<text x="${X + w / 2}" y="${Y - 6}" fill="${color}" font-size="18" font-weight="700" ${mid}>${esc(label)}</text>`;
      front.push(shape[kind]);
      for (const p of c.ports) {
        const px = X + p.x, py = Y + p.y;
        if (p.c) front.push(`<text x="${px - 3}" y="${py + 4}" fill="#8b949c" font-size="11" text-anchor="end">${esc(p.c)}</text>`);
        if (kind === 'box') front.push(`<text x="${px < X + w / 2 ? X + 6 : X + w - 6}" y="${py + 4}" fill="${color}" font-size="11" text-anchor="${px < X + w / 2 ? 'start' : 'end'}">${esc(p.p)}</text>`);
      }
    }
  };
  walk(r, 0, 0, 0);
  const laid = {}, gather = n => { (n.edges || []).forEach(e => { laid[e.id] = e; }); (n.children || []).forEach(gather); }; gather(r);
  const col = {}; for (const id in info) col[id] = info[id].color;
  for (const [e0, home] of edges) for (const e of [laid[e0.id]]) for (const q of e.sections || []) {
    const [ox, oy] = at[home];
    const pts = [q.startPoint, ...(q.bendPoints || []), q.endPoint], src = e.sources[0].split('::')[0];
    wires.push(`<polyline points="${pts.map(p => `${+(p.x + ox).toFixed(1)},${+(p.y + oy).toFixed(1)}`).join(' ')}" stroke="${info[src].kind === 'pin' ? '#fff' : col[src]}"/>`);
  }
  const W = Math.ceil(r.width + 20), H = Math.ceil(r.height + 20);
  fs.writeFileSync(outFile, `<svg xmlns="http://www.w3.org/2000/svg" width="${W}" height="${H}" viewBox="-10 -10 ${W} ${H}" font-family="monospace"><rect x="-10" y="-10" width="${W}" height="${H}" fill="#101214"/>${back.join('')}<g fill="none" stroke-width="1.3" stroke-opacity=".7">${wires.join('')}</g>${front.join('')}</svg>`);
  const lost = edges.filter(([e]) => !(laid[e.id].sections || []).length).length;
  if (lost) { console.error(`${lost} wires were not routed`); process.exit(1); }
}).catch(e => { console.error(e); process.exit(1); });
