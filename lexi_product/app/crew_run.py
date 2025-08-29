# app/crew_run.py
from pathlib import Path
import typer
from app.crew_agents import build_crew

cli = typer.Typer(add_completion=False, help="Run CrewAI pipeline on a PDF.")

@cli.command("run")
def run_cmd(
    pdf: Path = typer.Argument(..., help="Path to PDF"),
    out: Path = typer.Option("out_crew.json", help="Where to write the sidecar JSON"),
):
    pdf = pdf.resolve()
    out = out.resolve()
    crew = build_crew()
    result = crew.kickoff(inputs={"pdf_path": str(pdf), "out_path": str(out)})

    print("\n--- Crew Summary ---")
    print(result)

    if out.exists():
        print(f"\nWrote: {out}")
    else:
        print("\n(!) Expected output file not found. Check logs above.")

if __name__ == "__main__":
    cli()
