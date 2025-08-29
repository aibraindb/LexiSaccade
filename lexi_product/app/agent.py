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
