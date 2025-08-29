#!/usr/bin/env bash
set -euo pipefail

# Use the same conda env as before
# shellcheck disable=SC1091
source "$(conda info --base)/etc/profile.d/conda.sh"
conda activate lexi

# Make sure we have compatible versions (you already have these, this is idempotent)
pip install "langchain>=0.1.10,<0.2.0" crewai==0.28.8

# Optional: OpenAI path (works anywhere)
pip install "openai>=1.40.0" "langchain-openai==0.1.7" || true

# Optional: Ollama path (local LLM). Only needed if you want local LLM later.
pip install "langchain-community==0.2.6" || true

# Create .env template (safe to overwrite)
cat > lexi_product/.env <<'ENV'
# ==== Choose ONE LLM route (optional) ====
# OpenAI:
# OPENAI_API_KEY=sk-...
# LLM_MODEL=gpt-4o-mini

# Ollama (local):
# OLLAMA_BASE_URL=http://localhost:11434
# LLM_MODEL=ollama/llama3.1:8b

# General sampling (optional)
LLM_TEMPERATURE=0.1
ENV

echo "[crew] deps ready and .env written. NEXT: bash 41_add_crew_files.sh"
