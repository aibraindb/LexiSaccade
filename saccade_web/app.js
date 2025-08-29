/* Minimal agentic saccade over a PDF page using pdf.js.
 * Left: PDF canvas + SVG overlay (laser/highlights + connection lines)
 * Right: incrementally built "connected bounding box" list + tiny graph.
 */

const COLOR_MAP = {
  MonetaryAmount:"#e74c3c", Currency:"#8e44ad", Date:"#2980b9", DateInterval:"#16a085",
  Party:"#2ecc71", PostalAddress:"#27ae60", Account:"#f39c12", AccountIdentifier:"#d35400",
  Organization:"#c0392b", Transaction:"#7f8c8d", Description:"#34495e", Unknown:"#95a5a6"
};

const fileEl = document.getElementById('file');
const playEl = document.getElementById('play');
const pauseEl = document.getElementById('pause');
const resetEl = document.getElementById('reset');
const speedEl = document.getElementById('speed');
const clearGraphEl = document.getElementById('clearGraph');
const statusEl = document.getElementById('status');
const logEl = document.getElementById('log');
const graphEl = document.getElementById('graph');
const overlayEl = document.getElementById('overlay');
const viewerEl = document.getElementById('viewer');
const canvas = document.getElementById('pdfCanvas');
const ctx = canvas.getContext('2d');

let pdfDoc = null, page = null, viewport = null;
let items = [];          // [{text,bbox:[x0,y0,x1,y1], class, idx, line}]
let connections = [];    // [{from,to,type}]
let timer = null, cur = 0;

function legend() {
  const el = document.getElementById('legend');
  el.innerHTML = '';
  Object.entries(COLOR_MAP).forEach(([k,hex])=>{
    const span = document.createElement('span');
    span.className = 'badge';
    span.innerHTML = `<span class="swatch" style="background:${hex}"></span><code>${k}</code>`;
    el.appendChild(span);
  });
}

function fiboClass(t) {
  const DATE = /(^|\s)\d{1,2}[\/-]\d{1,2}[\/-]\d{2,4}(\s|$)/;
  const AMOUNT = /[+\-]?\$?\d{1,3}(,\d{3})*(\.\d{2})?/;
  if (DATE.test(t)) return 'Date';
  if (/\b(USD|EUR|GBP|JPY|INR)\b/i.test(t)) return 'Currency';
  if (AMOUNT.test(t)) return 'MonetaryAmount';
  if (/\b(Acct|Account|Routing|ABA)\b/i.test(t)) return 'AccountIdentifier';
  if (/\b[A-Za-z]+\s+(St\.?|Ave\.?|Rd\.?)\b/.test(t)) return 'PostalAddress';
  if (/\bBank\b|Wells\s*Fargo|Chase|Citi|Amex/i.test(t)) return 'Organization';
  return 'Description';
}
function isLabelish(t) {
  return /:\s*$/.test(t) ||
         /\b(account|routing|balance|total|period|from|to|address|currency|amount)\b/i.test(t);
}
function center(b) { return [(b[0]+b[2])/2, (b[1]+b[3])/2]; }

function sameLine(a,b) {
  const ay = (a[1]+a[3])/2, by = (b[1]+b[3])/2;
  return Math.abs(ay-by) < 12; // px threshold at scale~1.6
}
function bestNeighbor(i) {
  const a = items[i];
  let best = null, bestScore = 1e9;
  const [ax,ay] = center(a.bbox);
  items.forEach((b,j)=>{
    if (i===j) return;
    if (!sameLine(a.bbox, b.bbox)) return;
    const [bx,by] = center(b.bbox);
    const dx = bx-ax, dy = Math.abs(by-ay);
    if (dx <= 0) return; // prefer rightward
    const s = dx + 0.5*dy;
    if (s < bestScore) { bestScore=s; best={i,j}; }
  });
  return best;
}

function drawOverlay() {
  overlayEl.setAttribute('width', canvas.width);
  overlayEl.setAttribute('height', canvas.height);
  overlayEl.innerHTML = '';

  // boxes
  items.forEach((it,idx)=>{
    const color = (idx===cur) ? '#ff1f1f' : (COLOR_MAP[it.class] || COLOR_MAP.Unknown);
    const [x0,y0,x1,y1] = it.bbox;
    const r = document.createElementNS('http://www.w3.org/2000/svg','rect');
    r.setAttribute('x', x0); r.setAttribute('y', y0);
    r.setAttribute('width', x1-x0); r.setAttribute('height', y1-y0);
    r.setAttribute('fill', 'none'); r.setAttribute('stroke', color);
    r.setAttribute('stroke-width', (idx===cur)? '2.5' : '1.2');
    overlayEl.appendChild(r);
  });

  // connection lines
  connections.forEach(({from,to})=>{
    const [ax,ay] = center(items[from].bbox);
    const [bx,by] = center(items[to].bbox);
    const ln = document.createElementNS('http://www.w3.org/2000/svg','line');
    ln.setAttribute('x1', ax); ln.setAttribute('y1', ay);
    ln.setAttribute('x2', bx); ln.setAttribute('y2', by);
    ln.setAttribute('stroke', '#4ea1ff'); ln.setAttribute('stroke-width', '1.2');
    ln.setAttribute('stroke-dasharray', '4 3'); ln.setAttribute('opacity', '0.9');
    overlayEl.appendChild(ln);
  });
}

function appendLogRow(fromIdx, toIdx) {
  const row = document.createElement('div');
  row.className = 'row';
  const a = items[fromIdx], b = items[toIdx];
  row.innerHTML = `
    <div>
      <span class="badge"><span class="swatch" style="background:${COLOR_MAP[a.class]}"></span>${a.class}</span>
      <strong>${a.text}</strong>
      <small>→</small>
      <span class="badge"><span class="swatch" style="background:${COLOR_MAP[b.class]}"></span>${b.class}</span>
      <strong>${b.text}</strong>
    </div>`;
  logEl.prepend(row);
}

function drawGraph() {
  const W = graphEl.clientWidth || 480, H = graphEl.clientHeight || 260;
  graphEl.setAttribute('viewBox', `0 0 ${W} ${H}`);
  graphEl.innerHTML = '';
  // simple vertical flow: stream connections in order (dedupe nodes)
  const seen = new Map();
  const nodes = [];
  const edges = [];
  let y = 24, xLeft=100, xRight=360;

  connections.forEach((c,idx)=>{
    const aKey = 'n'+c.from, bKey = 'n'+c.to;
    if (!seen.has(aKey)) { seen.set(aKey, {id:aKey, i:c.from, x:xLeft, y:y}); nodes.push(seen.get(aKey)); y+=32; }
    if (!seen.has(bKey)) { seen.set(bKey, {id:bKey, i:c.to, x:xRight, y:y}); nodes.push(seen.get(bKey)); y+=32; }
    edges.push([seen.get(aKey), seen.get(bKey)]);
  });

  // edges
  edges.forEach(([A,B])=>{
    const ln = document.createElementNS('http://www.w3.org/2000/svg','line');
    ln.setAttribute('x1', A.x); ln.setAttribute('y1', A.y);
    ln.setAttribute('x2', B.x); ln.setAttribute('y2', B.y);
    ln.setAttribute('stroke', '#3a5d82'); ln.setAttribute('stroke-width', '1.2');
    graphEl.appendChild(ln);
  });

  // nodes
  nodes.forEach(N=>{
    const it = items[N.i]; const col = COLOR_MAP[it.class] || COLOR_MAP.Unknown;
    const g = document.createElementNS('http://www.w3.org/2000/svg','g');
    const r = document.createElementNS('http://www.w3.org/2000/svg','rect');
    r.setAttribute('x', N.x-90); r.setAttribute('y', N.y-12);
    r.setAttribute('width', 180); r.setAttribute('height', 24);
    r.setAttribute('rx', 6); r.setAttribute('fill', '#0f1318'); r.setAttribute('stroke', col); r.setAttribute('stroke-width','1.5');
    const t = document.createElementNS('http://www.w3.org/2000/svg','text');
    t.setAttribute('x', N.x-80); t.setAttribute('y', N.y+4); t.setAttribute('fill', '#cfe6ff'); t.setAttribute('font-size','11');
    t.textContent = it.text.slice(0,40);
    g.appendChild(r); g.appendChild(t);
    graphEl.appendChild(g);
  });
}

function orderItemsLinewise(rawItems) {
  // sort by y, then x (tolerant)
  const eps = 6;
  rawItems.sort((a,b)=>{
    const ay=(a.bbox[1]+a.bbox[3])/2, by=(b.bbox[1]+b.bbox[3])/2;
    if (Math.abs(ay-by) > eps) return ay - by;
    return a.bbox[0] - b.bbox[0];
  });
  // assign line ids
  let line = 0; let lastY = null;
  rawItems.forEach(it=>{
    const y = (it.bbox[1]+it.bbox[3])/2;
    if (lastY===null || Math.abs(y-lastY)>12) { line++; lastY = y; }
    it.line = line;
  });
  return rawItems;
}

async function renderPDF(data) {
  pdfDoc = await pdfjsLib.getDocument({data}).promise;
  page = await pdfDoc.getPage(1);
  viewport = page.getViewport({scale: 1.6});
  canvas.width = Math.floor(viewport.width);
  canvas.height = Math.floor(viewport.height);
  await page.render({canvasContext: ctx, viewport}).promise;

  // extract text
  const tc = await page.getTextContent();
  items = tc.items.map((it, idx)=>{
    // map transform: viewport.transform ∘ item.transform
    const m = pdfjsLib.Util.transform(viewport.transform, it.transform);
    const x = m[4], y = m[5];
    const fontSize = Math.hypot(m[0], m[1]);             // approximate
    const width = it.width * viewport.scale;             // pdf.js width is in text space
    const height = fontSize * 1.2;                       // add a little leading
    return {
      idx,
      text: it.str.trim(),
      bbox: [x, y - height, x + width, y],
      class: 'Unknown',
      line: 0
    };
  }).filter(it => it.text.length>0);

  // classify + order + draw
  items.forEach(it => it.class = fiboClass(it.text));
  orderItemsLinewise(items);
  connections = [];
  cur = 0;
  drawOverlay();
  drawGraph();
  statusEl.textContent = `Loaded: ${pdfDoc.numPages} page(s)`;
}

function step() {
  if (!items.length) return;
  // classify (already done), check if this is a label and link
  const it = items[cur];
  if (isLabelish(it.text)) {
    const pair = bestNeighbor(cur);
    if (pair && !connections.some(c=>c.from===pair.i && c.to===pair.j)) {
      connections.push({from: pair.i, to: pair.j, type: 'label-value'});
      appendLogRow(pair.i, pair.j);
      drawGraph();
    }
  }
  drawOverlay();
  cur = (cur + 1) % items.length;
}

document.getElementById('play').onclick = ()=>{
  if (timer) return;
  const delay = parseInt(speedEl.value,10) || 400;
  timer = setInterval(step, delay);
  statusEl.textContent = `Playing @ ${delay}ms`;
};
document.getElementById('pause').onclick = ()=>{
  if (timer) clearInterval(timer);
  timer = null;
  statusEl.textContent = 'Paused';
};
document.getElementById('reset').onclick = ()=>{
  cur = 0; connections = []; logEl.innerHTML=''; drawOverlay(); drawGraph();
  statusEl.textContent = 'Reset';
};
document.getElementById('clearGraph').onclick = ()=>{
  connections = []; logEl.innerHTML=''; drawGraph();
};

document.getElementById('file').addEventListener('change', async (ev)=>{
  const f = ev.target.files?.[0]; if (!f) return;
  statusEl.textContent = 'Loading…';
  const buf = await f.arrayBuffer();
  await renderPDF(buf);
});

legend();

// Auto-load bundled sample if present
fetch('samples/sample_statement.pdf').then(r=>{
  if (r.ok) return r.arrayBuffer();
}).then(buf=>{
  if (buf) renderPDF(buf);
}).catch(()=>{ /* ignore */ });
