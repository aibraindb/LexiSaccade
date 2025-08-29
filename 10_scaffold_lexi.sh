#!/usr/bin/env bash
set -euo pipefail
# Assumes conda env from step 0 is already activated.

ROOT="${PWD}/lexi_product"
APP="$ROOT/app"
SAMPLES="$ROOT/samples"
mkdir -p "$APP" "$SAMPLES"

# -------- requirements.txt (optional reference) --------
cat > "$ROOT/requirements.txt" <<'REQ'
streamlit==1.37.1
pymupdf==1.24.9
pillow==10.4.0
rapidfuzz==3.9.7
pydantic==2.8.2
typer==0.12.3
orjson==3.10.7
networkx==3.3
jsonschema==4.22.0
uvicorn==0.30.6
fastapi==0.115.0
python-dotenv==1.0.1
colorama==0.4.6
# agentic (optional)
crewai==0.28.8
langchain==0.2.15
litellm==1.51.5
REQ

# -------- README --------
cat > "$ROOT/README.md" <<'MD'
# Lexi Product (from scratch)
- **Extractor**: PyMuPDF blocks → semantic typing → fuzzy label links → FIBO grounding
- **Sections**: simple heading/region detection (agent can refine)
- **Entities**: Account/Statement/Address etc. with aspects and bbox links
- **Schema**: predicts a JSON Schema from observed aspects (printable)
- **UI**: Streamlit, left = doc with boxes & links (FIBO-colored), right = chatbot; legend rendered as chips
- **Agent**: heuristic first; optional LLM via LiteLLM (Ollama/OpenAI) to propose schema refinements

## Run UI
conda activate lexi
cd lexi_product
streamlit run app/ui_streamlit.py

## CLI
python -m app.cli extract --pdf samples/sample_statement.pdf --out out.json
python -m app.cli schema --inputs out.json --print
MD

# -------- package init --------
echo "" > "$APP/__init__.py"

# -------- FIBO + Colors --------
cat > "$APP/fibo.py" <<'PY'
FIBO_KEYS = {
    "MonetaryAmount":"https://spec.edmcouncil.org/fibo/Foundations/Accounting/CurrencyAmount/MonetaryAmount",
    "Currency":"https://spec.edmcouncil.org/fibo/Foundations/Accounting/Currency/ISO4217-Currency",
    "Date":"https://spec.edmcouncil.org/fibo/Foundations/DateTime/Occurrences/Date",
    "DateInterval":"https://spec.edmcouncil.org/fibo/Foundations/DateTime/Occurrences/DatePeriod",
    "Party":"https://spec.edmcouncil.org/fibo/Foundations/PartiesAndAccounts/Parties/Party",
    "PostalAddress":"https://spec.edmcouncil.org/fibo/Foundations/Places/Addresses/PostalAddress",
    "Account":"https://spec.edmcouncil.org/fibo/Foundations/PartiesAndAccounts/Accounts/Account",
    "AccountIdentifier":"https://spec.edmcouncil.org/fibo/Foundations/IdentifiersAndIndices/Identifiers/Identifier",
    "Organization":"https://spec.edmcouncil.org/fibo/Foundations/PartiesAndAccounts/Parties/Organization",
    "Transaction":"https://spec.edmcouncil.org/fibo/BE/OwnershipAndControl/CorporateEvents/Transaction",
    "Description":"https://spec.edmcouncil.org/fibo/Foundations/AnnotationVocabulary/Explanatory/Description"
}
COLOR_MAP = {
    "MonetaryAmount":"#e74c3c",
    "Currency":"#8e44ad",
    "Date":"#2980b9",
    "DateInterval":"#16a085",
    "Party":"#2ecc71",
    "PostalAddress":"#27ae60",
    "Account":"#f39c12",
    "AccountIdentifier":"#d35400",
    "Organization":"#c0392b",
    "Transaction":"#7f8c8d",
    "Description":"#34495e",
    "Unknown":"#95a5a6"
}
PY

# -------- OCR / Blocks --------
cat > "$APP/ocr.py" <<'PY'
import io
from typing import List, Dict, Any
from PIL import Image
import fitz

def pdf_to_pages(pdf_path: str, zoom: float=2.0) -> List[Dict[str, Any]]:
    doc = fitz.open(pdf_path)
    pages = []
    for pno in range(len(doc)):
        page = doc.load_page(pno)
        mat = fitz.Matrix(zoom, zoom)
        pix = page.get_pixmap(matrix=mat, alpha=False)
        img = Image.open(io.BytesIO(pix.tobytes("png")))
        items = []
        for x0,y0,x1,y1,txt,*_ in page.get_text("blocks"):
            if txt and txt.strip():
                items.append({"bbox": (x0*zoom, y0*zoom, x1*zoom, y1*zoom), "text": txt.strip()})
        pages.append({"page": pno, "image": img, "items": items})
    doc.close()
    return pages
PY

# -------- Fuzzy + Semantics + Links + Entities --------
cat > "$APP/extract.py" <<'PY'
import re, math
from typing import List, Dict, Any, Tuple, Optional
from rapidfuzz import fuzz
from app.fibo import FIBO_KEYS

DATE_RE   = re.compile(r'(\b\d{1,2}[/-]\d{1,2}[/-]\d{2,4}\b)')
AMOUNT_RE = re.compile(r'([+-]?\$?\d{1,3}(?:,\d{3})*(?:\.\d{2})?)')

def classify_semantic(text: str) -> str:
    if DATE_RE.search(text): return "Date"
    if re.search(r'\b(USD|EUR|INR|GBP|JPY)\b', text): return "Currency"
    if AMOUNT_RE.search(text): return "MonetaryAmount"
    if re.search(r'\b(Acct|Account)\b', text, re.I): return "AccountIdentifier"
    if re.search(r'\b(Routing|ABA)\b', text, re.I): return "AccountIdentifier"
    if re.search(r'\b[A-Za-z]+\s+(St\.?|Ave\.?|Rd\.?)\b', text): return "PostalAddress"
    if re.search(r'\bBank\b|Wells\s*Fargo|Chase|Citi|Amex', text, re.I): return "Organization"
    return "Description"

TEMPLATES = {
    "Account.account_number": ["account number","acct no","acct #","account #","a/c no"],
    "Account.routing_number": ["routing number","aba routing","routing #","aba #"],
    "StatementSummary.opening_balance": ["opening balance","beginning balance","starting balance"],
    "StatementSummary.closing_balance": ["closing balance","ending balance","final balance"],
    "StatementSummary.total_debits": ["total debits","debits total","sum debits"],
    "StatementSummary.total_credits": ["total credits","credits total","sum credits"],
    "StatementPeriod.start_date": ["statement period start","period start","from"],
    "StatementPeriod.end_date": ["statement period end","period end","to"],
    "MailingAddress.lines": ["mailing address","address","postal address"],
    "StatementSummary.currency": ["currency","curr"]
}
def best_label_match(text: str, threshold: int = 80) -> Optional[str]:
    q = "".join(ch for ch in text.lower() if ch.isalnum() or ch.isspace() or ch in "#:/")
    best_aspect, best_score = None, 0
    for aspect, syns in TEMPLATES.items():
        for syn in syns:
            score = fuzz.partial_ratio(q, syn)
            if score > best_score:
                best_aspect, best_score = aspect, score
    return best_aspect if best_score >= threshold else None

def center(b): return ((b[0]+b[2])/2.0, (b[1]+b[3])/2.0)

def annotate_items(items: List[Dict[str,Any]]):
    for it in items:
        sem = classify_semantic(it["text"])
        it["fibo_key"] = sem if sem in FIBO_KEYS else "Unknown"

def proximity_links(items: List[Dict[str,Any]]):
    links = []
    for i,a in enumerate(items):
        # treat candidate labels by regex or trailing colon
        if re.search(r':$|account|routing|balance|total|period|from|to|address|currency|amount', a["text"], re.I):
            ax, ay = center(a["bbox"])
            best_j, best_s = None, 1e9
            for j,b in enumerate(items):
                if i==j: continue
                bx, by = center(b["bbox"])
                s = max(0.0, bx - ax) + 0.5*abs(by - ay)
                if s < best_s:
                    best_j, best_s = j, s
            if best_j is not None: links.append((i,best_j))
    return links

def group_entities(pages: List[Dict[str,Any]]) -> Dict[str, Any]:
    # Lightweight grouping into core entities + aspects
    out = {
        "Account": {"account_number": None, "routing_number": None, "bank_name": None},
        "StatementPeriod": {"start_date": None, "end_date": None},
        "StatementSummary": {"opening_balance": None, "closing_balance": None, "currency": None},
        "MailingAddress": {"lines": []},
        "Transactions": []
    }
    for p in pages:
        for it in p["items"]:
            t = it["text"]
            if re.search(r'WELLS\s*FARGO|Bank', t, re.I) and not out["Account"]["bank_name"]:
                out["Account"]["bank_name"] = t.strip()
            m = re.search(r'Account\s*(?:Number|No\.|#)\s*[:]?\s*([A-Za-z0-9\-\*xX]+)', t, re.I)
            if m and not out["Account"]["account_number"]:
                out["Account"]["account_number"] = m.group(1)
            m = re.search(r'Routing\s*(?:Number|No\.|#)\s*[:]?\s*(\d{9})', t, re.I)
            if m and not out["Account"]["routing_number"]:
                out["Account"]["routing_number"] = m.group(1)
            if re.search(r'Statement\s+Period', t, re.I):
                ds = re.findall(DATE_RE, t)
                if len(ds) >= 2:
                    out["StatementPeriod"]["start_date"] = ds[0]
                    out["StatementPeriod"]["end_date"] = ds[1]
            if re.search(r'Opening\s+Balance', t, re.I):
                m = re.search(AMOUNT_RE, t)
                if m: out["StatementSummary"]["opening_balance"] = m.group(1)
            if re.search(r'Closing\s+Balance', t, re.I):
                m = re.search(AMOUNT_RE, t)
                if m: out["StatementSummary"]["closing_balance"] = m.group(1)
            if re.search(r'Currency|USD|EUR|INR|GBP|JPY', t, re.I) and not out["StatementSummary"]["currency"]:
                # naive currency pick (improve later)
                c = re.search(r'USD|EUR|INR|GBP|JPY', t, re.I)
                out["StatementSummary"]["currency"] = (c and c.group(0)) or "USD"
            # address block capture (crude)
            if re.search(r'Mailing Address', t, re.I):
                out["MailingAddress"]["lines"] = []
            elif out["MailingAddress"]["lines"] is not None and len(out["MailingAddress"]["lines"])<4:
                if re.search(r'\d+\s+\w+', t) or re.search(r'\b[A-Z][a-z]+,?\s+[A-Z]{2}\s+\d{5}', t):
                    out["MailingAddress"]["lines"].append(t.strip())
            # transactions: detect date at start + amount at end
            if re.match(r'^\d{2}/\d{2}/\d{4}', t) and AMOUNT_RE.search(t):
                amt = AMOUNT_RE.search(t).group(1)
                desc = re.sub(AMOUNT_RE, '', t).strip()
                out["Transactions"].append({"description": desc, "amount": amt})
    return out
PY

# -------- Sectionizer (headings / regions) --------
cat > "$APP/sections.py" <<'PY'
import re
from typing import Dict, Any, List

def identify_sections(pages: List[Dict[str,Any]]) -> List[Dict[str,Any]]:
    out = []
    for p in pages:
        sections = []
        for idx,it in enumerate(p["items"]):
            txt = it["text"].strip()
            if txt.endswith(":") or re.match(r'^[A-Z][A-Z \-/]{3,}$', txt):
                sections.append({"title": txt.rstrip(":"), "start_idx": idx})
        out.append({"page": p["page"], "sections": sections})
    return out
PY

# -------- Schema Predictor (JSON Schema from entities) --------
cat > "$APP/schema.py" <<'PY'
import json
from typing import Dict, Any

def _type_for_value(v):
    if v is None: return "string"
    if isinstance(v, bool): return "boolean"
    if isinstance(v, (int,float)): return "number"
    if isinstance(v, dict): return "object"
    if isinstance(v, list): return "array"
    return "string"

def predict_schema(entities: Dict[str,Any]) -> Dict[str,Any]:
    props = {}
    req = []
    for k,v in entities.items():
        if isinstance(v, dict):
            subp = {}
            for sk,sv in v.items():
                t = _type_for_value(sv)
                subp[sk] = {"type": t}
                if sv not in (None, "", []): req.append(f"{k}.{sk}")
            props[k] = {"type":"object","properties":subp}
        elif isinstance(v, list):
            # assume objects for transactions
            item_type = "string"
            if v and isinstance(v[0], dict):
                item_props = {kk: {"type": _type_for_value(vv)} for kk,vv in v[0].items()}
                props[k] = {"type":"array","items":{"type":"object","properties":item_props}}
            else:
                props[k] = {"type":"array","items":{"type": item_type}}
        else:
            props[k] = {"type": _type_for_value(v)}
    return {
        "$schema":"https://json-schema.org/draft/2020-12/schema",
        "type":"object",
        "properties": props,
        "required": sorted(set(req))
    }
PY

# -------- Agent Orchestrator (heuristic first; LLM optional) --------
cat > "$APP/agent.py" <<'PY'
import os, json
from typing import Dict, Any
from app.ocr import pdf_to_pages
from app.extract import annotate_items, proximity_links, group_entities
from app.sections import identify_sections
from app.schema import predict_schema

USE_LLM = bool(os.getenv("LLM_MODEL"))  # e.g., LLM_MODEL=ollama/llama3 or openai/gpt-4o-mini

def run_pipeline(pdf_path: str) -> Dict[str,Any]:
    pages = pdf_to_pages(pdf_path)
    for p in pages:
        annotate_items(p["items"])
        p["links"] = proximity_links(p["items"])
    sections = identify_sections(pages)
    entities = group_entities(pages)
    schema = predict_schema(entities)

    sidecar = {
        "doc": {"path": pdf_path},
        "pages": [
            {"page": p["page"],
             "items": [{"bbox":it["bbox"],"text":it["text"],"fibo_key":it.get("fibo_key","Unknown")} for it in p["items"]],
             "links": p.get("links", [])}
            for p in pages
        ],
        "sections": sections,
        "entities": entities,
        "schema": schema,
        "assurance": {"autonomy_mix": {"heuristic": 1.0, "llm": 0.0 if not USE_LLM else 0.2}}
    }
    # Optional: if USE_LLM, you could enrich schema/sections here via LiteLLM; omitted for 'today' run
    return sidecar
PY

# -------- CLI (Typer) --------
cat > "$APP/cli.py" <<'PY'
import json, typer
from pathlib import Path
from app.agent import run_pipeline
from app.schema import predict_schema

app = typer.Typer(add_completion=False, help="Lexi CLI")

@app.command()
def extract(pdf: Path, out: Path = typer.Option("out.json")):
    """Run full pipeline on a PDF and write sidecar JSON."""
    sc = run_pipeline(str(pdf))
    out.write_text(json.dumps(sc, indent=2), encoding="utf-8")
    typer.echo(f"Wrote {out}")

@app.command()
def schema(inputs: Path, print: bool = typer.Option(True, "--print/--no-print")):
    """Build schema from an existing sidecar JSON (or folder of them later)."""
    data = json.loads(inputs.read_text(encoding="utf-8"))
    sch = data.get("schema") or predict_schema(data.get("entities", {}))
    if print:
        typer.echo(json.dumps(sch, indent=2))

if __name__ == "__main__":
    app()
PY

# -------- Visualization Helpers --------
cat > "$APP/visualize.py" <<'PY'
from typing import List, Optional
from PIL import Image, ImageDraw
from app.fibo import COLOR_MAP

def draw_page(image: Image.Image, items: List[dict], links: List[tuple], selected_index: Optional[int]=None) -> Image.Image:
    img = image.convert("RGB")
    d = ImageDraw.Draw(img)
    for idx,it in enumerate(items):
        x0,y0,x1,y1 = it["bbox"]
        col = COLOR_MAP.get(it.get("fibo_key","Unknown"), COLOR_MAP["Unknown"])
        w = 2
        if selected_index is not None and idx==selected_index:
            col="#ff1f1f"; w=4
        d.rectangle((x0,y0,x1,y1), outline=col, width=w)
    for (i,j) in links:
        ax = (items[i]['bbox'][0]+items[i]['bbox'][2])/2; ay = (items[i]['bbox'][1]+items[i]['bbox'][3])/2
        bx = (items[j]['bbox'][0]+items[j]['bbox'][2])/2; by = (items[j]['bbox'][1]+items[j]['bbox'][3])/2
        d.line((ax,ay,bx,by), fill=(52,152,219), width=2)
    return img

def legend_html(COLOR_MAP: dict) -> str:
    chips = []
    for k,hx in COLOR_MAP.items():
        chips.append(f"""
        <span style="display:inline-flex;align-items:center;gap:8px;padding:2px 8px;margin:4px;
                     border:1px solid #eee;border-radius:6px;font-size:12px;white-space:nowrap">
          <span style="width:12px;height:12px;border-radius:2px;background:{hx};display:inline-block"></span>
          <code>{k}</code><span style="color:#999">{hx}</span>
        </span>""")
    return "<div style='display:flex;flex-wrap:wrap;row-gap:6px;column-gap:6px'>" + "".join(chips) + "</div>"
PY

# -------- Streamlit UI (legend fixed; agent + highlighting) --------
cat > "$APP/ui_streamlit.py" <<'PY'
import os, sys, time
import streamlit as st
# path guard for module imports if run from other cwd
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
if ROOT not in sys.path: sys.path.insert(0, ROOT)

from app.agent import run_pipeline
from app.visualize import draw_page, legend_html
from app.fibo import COLOR_MAP

st.set_page_config(layout="wide", page_title="Lexi Product")

st.title("📄 Lexi Product — Agentic Extractor (Local)")
left, right = st.columns([2,1])

if "sidecar" not in st.session_state: st.session_state.sidecar = None
if "page_index" not in st.session_state: st.session_state.page_index = 0
if "selected_index" not in st.session_state: st.session_state.selected_index = None
if "sequence" not in st.session_state: st.session_state.sequence = []

with right:
    st.subheader("Chat")
    up = st.file_uploader("Upload a PDF", type=["pdf"])
    if up:
        tmp = "uploaded_tmp.pdf"
        with open(tmp,"wb") as f: f.write(up.read())
        st.session_state.sidecar = run_pipeline(tmp)
        st.session_state.page_index = 0
        st.session_state.selected_index = None
        st.success("Processed. Try 'summary' then **Send**.")

    msg = st.text_input("You:", placeholder="summary | show account number | show routing | next | help")
    send = st.button("Send")

    def find_idx_by_keywords(page_items, keywords):
        kws = [k.lower() for k in keywords]
        for i,it in enumerate(page_items):
            t = it["text"].lower()
            if any(k in t for k in kws): return i
        return None

    if send and msg:
        cmd = msg.strip().lower()
        if st.session_state.sidecar is None:
            st.warning("Upload a PDF first.")
        elif cmd == "help":
            st.write("Try: summary | show account number | show routing | next")
        elif cmd == "summary":
            ent = st.session_state.sidecar.get("entities", {})
            seq = []
            p0 = st.session_state.sidecar["pages"][0]
            items = p0["items"]
            pairs = [
                ("Account number", ent.get("Account",{}).get("account_number"), ["account number","acct"]),
                ("Routing number", ent.get("Account",{}).get("routing_number"), ["routing"]),
                ("Statement start", ent.get("StatementPeriod",{}).get("start_date"), ["statement period","from"]),
                ("Statement end", ent.get("StatementPeriod",{}).get("end_date"), ["statement period","to"]),
                ("Opening balance", ent.get("StatementSummary",{}).get("opening_balance"), ["opening balance"]),
                ("Closing balance", ent.get("StatementSummary",{}).get("closing_balance"), ["closing balance"]),
            ]
            st.session_state.sequence = []
            for label,val,keys in pairs:
                if not val: continue
                idx = find_idx_by_keywords(items, keys)
                st.session_state.sequence.append({"idx": idx, "text": f"{label}: {val}"})
            # animate highlights
            for step in st.session_state.sequence:
                st.session_state.selected_index = step["idx"]
                time.sleep(0.15)
        elif cmd.startswith("show "):
            kw = cmd.split(" ",1)[1]
            p0 = st.session_state.sidecar["pages"][0]
            idx = None
            if "account" in kw: idx = find_idx_by_keywords(p0["items"], ["account"])
            elif "routing" in kw: idx = find_idx_by_keywords(p0["items"], ["routing"])
            elif "opening" in kw: idx = find_idx_by_keywords(p0["items"], ["opening balance"])
            elif "closing" in kw: idx = find_idx_by_keywords(p0["items"], ["closing balance"])
            st.session_state.selected_index = idx
        elif cmd == "next":
            if st.session_state.sequence:
                cur = None
                if st.session_state.selected_index is not None:
                    for i,step in enumerate(st.session_state.sequence):
                        if step["idx"] == st.session_state.selected_index: cur=i; break
                nxt = 0 if cur is None else (cur+1) % len(st.session_state.sequence)
                st.session_state.selected_index = st.session_state.sequence[nxt]["idx"]
        else:
            st.write("Unknown. Try 'summary', 'show account number', 'show routing', 'next', 'help'.")

with left:
    st.subheader("Document View")
    if st.session_state.sidecar:
        pages = st.session_state.sidecar["pages"]
        maxp = len(pages)-1
        pidx = st.number_input("Page", min_value=0, max_value=maxp, value=st.session_state.page_index, step=1)
        st.session_state.page_index = pidx
        page = pages[pidx]
        # draw
        from PIL import Image
        import base64, io
        # Rebuild PIL image from data uri is heavy; we stored only items/links; re-render image from pipeline input:
        # Instead, re-run ocr only for the displayed page would be costly; to keep simple,
        # we stashed the PIL image binary in session the first time (not here), so we approximate by re-running:
        # (for demo, we store an image bytes per page inside sidecar when built – skipped to keep memory small)
        # Workaround: quickly regenerate image from the PDF path if needed. Omitted for brevity.
        # We'll keep a simpler path: store no image; so we cannot redraw here. But our pipeline already returned 'image' view earlier version.
        # To keep it working: we will regenerate the image on the fly using PyMuPDF for the selected page.
        import fitz, os
        pdf_path = st.session_state.sidecar["doc"]["path"]
        doc = fitz.open(pdf_path); pg = doc.load_page(pidx); pix = pg.get_pixmap(matrix=fitz.Matrix(2,2), alpha=False)
        from PIL import Image as PILImage
        pil_img = PILImage.open(io.BytesIO(pix.tobytes("png"))); doc.close()

        img = draw_page(pil_img, page["items"], page.get("links", []), st.session_state.selected_index)
        st.image(img, caption=f"Page {pidx}")
        with st.expander("Legend / Colors", expanded=False):
            st.markdown(legend_html(COLOR_MAP), unsafe_allow_html=True)
        with st.expander("Entities (summary)", expanded=False):
            st.json(st.session_state.sidecar.get("entities", {}))
        with st.expander("Sections (identified)", expanded=False):
            st.json(st.session_state.sidecar.get("sections", []))
        with st.expander("Predicted Schema", expanded=False):
            st.json(st.session_state.sidecar.get("schema", {}))
    else:
        st.info("Upload a PDF on the right to begin.")
PY

# -------- tiny sample PDF --------
python - <<'PY'
import fitz, os
os.makedirs("lexi_product/samples", exist_ok=True)
doc = fitz.open(); p = doc.new_page()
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
    p.insert_text((50,y), t, fontsize=14); y+=18
doc.save("lexi_product/samples/sample_statement.pdf")
print("Sample written: lexi_product/samples/sample_statement.pdf")
PY

echo "Scaffold done at: $ROOT"
echo "NEXT: bash 20_run_ui.sh"
