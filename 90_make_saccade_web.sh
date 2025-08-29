#!/usr/bin/env bash
set -euo pipefail

ROOT="$(pwd)/saccade_web"
mkdir -p "$ROOT" "$ROOT/samples"

# ----- minimal server script -----
cat > "$ROOT/start_server.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
PORT=${1:-8088}
echo "Serving on http://localhost:$PORT"
python3 -m http.server "$PORT"
SH
chmod +x "$ROOT/start_server.sh"

# ----- index.html -----
cat > "$ROOT/index.html" <<'HTML'
<!doctype html>
<html>
<head>
  <meta charset="utf-8">
  <title>Saccade Agent — Connected Bounding Boxes</title>
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <link rel="preconnect" href="https://fonts.googleapis.com">
  <style>
    :root {
      --bg:#0b0d10; --panel:#12161b; --muted:#8ba0b3; --line:#213040; --accent:#4ea1ff;
      --bad:#ff5566; --good:#22cc88;
      --MonetaryAmount:#e74c3c; --Currency:#8e44ad; --Date:#2980b9; --DateInterval:#16a085;
      --Party:#2ecc71; --PostalAddress:#27ae60; --Account:#f39c12; --AccountIdentifier:#d35400;
      --Organization:#c0392b; --Transaction:#7f8c8d; --Description:#34495e; --Unknown:#95a5a6;
    }
    * { box-sizing: border-box; }
    body { margin:0; background:var(--bg); color:#e6edf3; font-family: ui-sans-serif, system-ui, -apple-system, Segoe UI, Roboto, Arial; }
    header { padding:10px 14px; border-bottom:1px solid var(--line); background:#0f1318; position:sticky; top:0; z-index:2; }
    header h1 { margin:0; font-size:16px; font-weight:600; letter-spacing:.2px; }
    .wrap { display:grid; grid-template-columns: 1.5fr 1fr; gap:10px; padding:10px; height:calc(100vh - 48px); }
    .left, .right { background:var(--panel); border:1px solid var(--line); border-radius:12px; overflow:hidden; display:flex; flex-direction:column; }
    .controls { display:flex; gap:8px; padding:8px; border-bottom:1px solid var(--line); align-items:center; background:#0f1318; }
    .controls input[type="file"] { color:var(--muted); }
    .controls button, .controls select { background:#1a212a; color:#dfe7ef; border:1px solid var(--line); padding:6px 10px; border-radius:8px; }
    .viewer { position:relative; flex:1; overflow:auto; }
    canvas.pdf { display:block; margin:0 auto; background:#101419; }
    svg#overlay { position:absolute; left:0; top:0; pointer-events:none; }
    .right .log { padding:10px; overflow:auto; flex:1; }
    .badge { display:inline-flex; align-items:center; gap:6px; border:1px solid var(--line); padding:3px 6px; border-radius:6px; font-size:12px; margin:2px; background:#0f1318; }
    .swatch { width:10px; height:10px; border-radius:2px; display:inline-block; }
    .row { border-bottom:1px dashed #203141; padding:8px 4px; }
    .row small { color:#94A3B8; }
    .graph { border-top:1px solid var(--line); padding:8px; height:260px; }
    .graph svg { width:100%; height:100%; background:#0f1318; }
    .legend { border-top:1px solid var(--line); padding:8px; display:flex; flex-wrap:wrap; gap:6px; }
    .stat { color:#8ba0b3; font-size:12px; }
  </style>
</head>
<body>
<header><h1>📄 Saccade Agent — Connected Bounding Boxes (pdf.js)</h1></header>
<div class="wrap">
  <div class="left">
    <div class="controls">
      <input id="file" type="file" accept="application/pdf">
      <button id="play">▶ Play</button>
      <button id="pause">⏸ Pause</button>
      <button id="reset">↺ Reset</button>
      <label class="stat">Speed
        <select id="speed">
          <option value="800">slow</option>
          <option value="400" selected>normal</option>
          <option value="200">fast</option>
          <option value="100">very fast</option>
        </select>
      </label>
    </div>
    <div class="viewer" id="viewer">
      <canvas id="pdfCanvas" class="pdf"></canvas>
      <svg id="overlay"></svg>
    </div>
  </div>
  <div class="right">
    <div class="controls">
      <button id="clearGraph">🧹 Clear</button>
      <span id="status" class="stat">Idle</span>
    </div>
    <div class="log" id="log"></div>
    <div class="graph">
      <svg id="graph"></svg>
    </div>
    <div class="legend" id="legend"></div>
  </div>
</div>

<script src="pdf.min.js"></script>
<script>pdfjsLib.GlobalWorkerOptions.workerSrc = 'pdf.worker.min.js';</script>
<script src="app.js"></script>
</body>
</html>
HTML

# ----- app.js -----
cat > "$ROOT/app.js" <<'JS'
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
JS

# ----- pdf.js binaries (local copies) -----
# Pull prebuilt assets; you can swap to another CDN/version if you like.
curl -fsSL https://cdnjs.cloudflare.com/ajax/libs/pdf.js/4.2.67/pdf.min.js -o "$ROOT/pdf.min.js"
curl -fsSL https://cdnjs.cloudflare.com/ajax/libs/pdf.js/4.2.67/pdf.worker.min.js -o "$ROOT/pdf.worker.min.js"

# ----- sample PDF via Python (uses PyMuPDF if available; else static minimal PDF) -----
python3 - <<'PY' || true
import fitz, os, sys
p = "saccade_web/samples/sample_statement.pdf"
os.makedirs(os.path.dirname(p), exist_ok=True)
doc = fitz.open(); page = doc.new_page()
y=50
for t in [
 "WELLS FARGO BANK",
 "Account Number: XXXX1234",
 "Routing Number: 021000021",
 "Statement Period: 05/15/2019 - 06/14/2019",
 "Opening Balance: $1,234.56",
 "Closing Balance: $1,678.90",
 "Total Debits: $400.00",
 "Total Credits: $844.34",
 "Transactions:",
 "05/16/2019  Coffee Shop        -$4.50",
 "05/18/2019  Payroll Deposit     $500.00",
 "06/10/2019  Grocery Store       -$120.30",
 "Mailing Address:",
 "Mr. John Doe",
 "2 Post Alley",
 "Seattle, WA 98101",
]:
    page.insert_text((50,y), t, fontsize=14); y+=18
doc.save(p); print("wrote", p)
PY

# Fallback tiny PDF if PyMuPDF is not installed
if [ ! -s "$ROOT/samples/sample_statement.pdf" ]; then
  cat > "$ROOT/samples/sample_statement.pdf" <<'PDF'
%PDF-1.4
%âãÏÓ
1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj
2 0 obj<</Type/Pages/Count 1/Kids[3 0 R]>>endobj
3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 595 842]/Contents 4 0 R/Resources<</Font<</F1 5 0 R>>>>>>endobj
4 0 obj<</Length 325>>stream
BT /F1 14 Tf 50 770 Td (WELLS FARGO BANK) Tj
0 -18 Td (Account Number: XXXX1234) Tj
0 -18 Td (Routing Number: 021000021) Tj
0 -18 Td (Statement Period: 05/15/2019 - 06/14/2019) Tj
0 -18 Td (Opening Balance: $1,234.56) Tj
0 -18 Td (Closing Balance: $1,678.90) Tj
0 -18 Td (Total Debits: $400.00) Tj
0 -18 Td (Total Credits: $844.34) Tj
0 -36 Td (Transactions:) Tj
0 -18 Td (05/16/2019  Coffee Shop        -$4.50) Tj
0 -18 Td (05/18/2019  Payroll Deposit     $500.00) Tj
0 -18 Td (06/10/2019  Grocery Store       -$120.30) Tj
0 -36 Td (Mailing Address:) Tj
0 -18 Td (Mr. John Doe) Tj
0 -18 Td (2 Post Alley) Tj
0 -18 Td (Seattle, WA 98101) Tj
ET endstream endobj
5 0 obj<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>endobj
xref 0 6
0000000000 65535 f 
0000000010 00000 n 
0000000054 00000 n 
0000000103 00000 n 
0000000283 00000 n 
0000000645 00000 n 
trailer<</Size 6/Root 1 0 R>>startxref 706 %%EOF
PDF
fi

echo "Done. Now:"
echo "  cd saccade_web"
echo "  ./start_server.sh"
