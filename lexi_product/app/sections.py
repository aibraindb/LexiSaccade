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
