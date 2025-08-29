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
