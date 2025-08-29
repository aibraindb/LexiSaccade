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
