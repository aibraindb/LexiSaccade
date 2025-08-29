#!/usr/bin/env bash
set -euo pipefail
ROOT="$(pwd)/lexi_product"
APP="$ROOT/app"

mkdir -p "$APP"

# --- crew agents/tasks (lean; tools do the work) ---
cat > "$APP/crew_agents.py" <<'PY'
import os, json
from typing import Dict, Any
from dotenv import load_dotenv

from crewai import Agent, Task, Crew, Process
# LangChain LLMs
LLM_MODEL = os.getenv("LLM_MODEL", "").strip()
def _make_llm():
    # Lazy import so we don't hard-require any LLM to run today
    if LLM_MODEL.startswith("ollama/"):
        from langchain_community.chat_models import ChatOllama
        base = os.getenv("OLLAMA_BASE_URL", "http://localhost:11434")
        model = LLM_MODEL.split("/",1)[1]
        return ChatOllama(base_url=base, model=model, temperature=float(os.getenv("LLM_TEMPERATURE","0.1")))
    else:
        from langchain_openai import ChatOpenAI
        model = LLM_MODEL or "gpt-4o-mini"  # will error at runtime if no OPENAI_API_KEY set, but not needed today
        return ChatOpenAI(model=model, temperature=float(os.getenv("LLM_TEMPERATURE","0.1")))

# Our heuristic pipeline & helpers
from app.agent import run_pipeline

# Simple "tools" as plain callables (CrewAI can call these directly)
def tool_run_pipeline(pdf_path: str) -> str:
    """Run the full heuristic pipeline on a PDF path and return a sidecar JSON string."""
    sidecar = run_pipeline(pdf_path)
    return json.dumps(sidecar)

def tool_summarize_entities(sidecar_json: str) -> str:
    """Produce a compact human summary for the chat/QA."""
    data = json.loads(sidecar_json)
    ent = data.get("entities", {})
    acct = ent.get("Account", {})
    per  = ent.get("StatementPeriod", {})
    summ = ent.get("StatementSummary", {})
    lines = []
    if acct.get("bank_name"): lines.append(f"Bank: {acct.get('bank_name')}")
    if acct.get("account_number"): lines.append(f"Account: {acct.get('account_number')}")
    if acct.get("routing_number"): lines.append(f"Routing: {acct.get('routing_number')}")
    if per.get("start_date") or per.get("end_date"):
        lines.append(f"Period: {per.get('start_date','?')} → {per.get('end_date','?')}")
    if summ.get("opening_balance"): lines.append(f"Opening: {summ.get('opening_balance')}")
    if summ.get("closing_balance"): lines.append(f"Closing: {summ.get('closing_balance')}")
    return " | ".join(lines) or "No key fields found."

def tool_write_json(sidecar_json: str, out_path: str) -> str:
    with open(out_path, "w", encoding="utf-8") as f:
        f.write(sidecar_json)
    return out_path

def build_crew() -> Crew:
    # LLM is optional TODAY; tools do the work. If you export LLM_MODEL, agents will use it for reasoning/refinement.
    llm = None
    try:
        load_dotenv()
        if os.getenv("OPENAI_API_KEY") or LLM_MODEL.startswith("ollama/"):
            llm = _make_llm()
    except Exception:
        llm = None  # keep going without an llm

    extractor = Agent(
        role="Extractor",
        goal="Extract atoms, link label→value, map to FIBO classes, assemble entities and sections.",
        backstory="You are a meticulous banking-doc analyst focused on accurate structure.",
        verbose=False,
        llm=llm,
        allow_delegation=False
    )
    summarizer = Agent(
        role="Summarizer",
        goal="Summarize the extracted entities for quick human review.",
        backstory="You produce concise, audit-friendly summaries.",
        verbose=False,
        llm=llm,
        allow_delegation=False
    )
    publisher = Agent(
        role="Publisher",
        goal="Persist artifacts to disk and report final locations.",
        backstory="You finalize outputs for downstream workflows.",
        verbose=False,
        llm=llm,
        allow_delegation=False
    )

    t1 = Task(
        description="Run the heuristic pipeline on {pdf_path} and return a sidecar JSON string.",
        expected_output="A JSON string containing pages/items/links/sections/entities/schema.",
        agent=extractor,
        tools=[tool_run_pipeline],
        output_json=True
    )
    t2 = Task(
        description="Summarize the key entities from the sidecar JSON string.",
        expected_output="A one-line human summary of key fields.",
        agent=summarizer,
        tools=[tool_summarize_entities],
        context=[t1],
        output_json=False
    )
    t3 = Task(
        description="Write the sidecar JSON to {out_path} and return the written path.",
        expected_output="The absolute path to the written JSON.",
        agent=publisher,
        tools=[tool_write_json],
        context=[t1],
        output_json=False
    )

    return Crew(agents=[extractor, summarizer, publisher], tasks=[t1, t2, t3], process=Process.sequential)
PY

# --- crew runner (Typer CLI) ---
cat > "$APP/crew_run.py" <<'PY'
import json
from pathlib import Path
import typer
from app.crew_agents import build_crew

cli = typer.Typer(add_completion=False, help="Run CrewAI pipeline on a PDF.")

@cli.command()
def run(pdf: Path, out: Path = typer.Option("out_crew.json", help="Where to write the sidecar JSON")):
    """Kick off the crew on a single PDF and write sidecar JSON."""
    pdf = pdf.resolve()
    out = out.resolve()
    crew = build_crew()
    result = crew.kickoff(inputs={"pdf_path": str(pdf), "out_path": str(out)})

    # Crew returns a combined text; our Task t3 writes the file.
    print("\n--- Crew Summary ---")
    print(result)

    if out.exists():
        print(f"\nWrote: {out}")
    else:
        print("\n(!) Expected output file not found. Check logs above.")

if __name__ == "__main__":
    cli()
PY

echo "[crew] files added:"
echo "  - $APP/crew_agents.py"
echo "  - $APP/crew_run.py"
echo "NEXT:"
echo "  1) conda activate lexi"
echo "  2) cd lexi_product"
echo "  3) python -m app.crew_run run samples/sample_statement.pdf --out out_crew.json"
