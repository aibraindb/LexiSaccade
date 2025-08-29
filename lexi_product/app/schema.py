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
