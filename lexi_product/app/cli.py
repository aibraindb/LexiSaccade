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
