#!/usr/bin/env bash
set -euo pipefail

ENV_NAME="lexi"
PY_VER="3.10"

# load conda
if ! command -v conda >/dev/null 2>&1; then
  echo "Conda not found. Install Miniconda/Anaconda first." >&2
  exit 1
fi
# shellcheck disable=SC1091
source "$(conda info --base)/etc/profile.d/conda.sh"

conda create -y -n "$ENV_NAME" python="$PY_VER"
conda activate "$ENV_NAME"

python -m pip install --upgrade pip setuptools wheel

# core stack
pip install \
  streamlit==1.37.1 \
  pymupdf==1.24.9 \
  pillow==10.4.0 \
  rapidfuzz==3.9.7 \
  pydantic==2.8.2 \
  typer==0.12.3 \
  orjson==3.10.7 \
  networkx==3.3 \
  jsonschema==4.22.0 \
  uvicorn==0.30.6 \
  fastapi==0.115.0 \
  python-dotenv==1.0.1 \
  colorama==0.4.6

# agentic (compatible pins)
pip install "langchain>=0.1.10,<0.2.0" crewai==0.28.8

# optional; best-effort
pip install --upgrade litellm || echo "litellm optional: skipping"

echo "Conda env '$ENV_NAME' ready."
echo "NEXT: bash 10_scaffold_lexi.sh"
