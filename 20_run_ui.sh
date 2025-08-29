#!/usr/bin/env bash
set -euo pipefail
# shellcheck disable=SC1091
source "$(conda info --base)/etc/profile.d/conda.sh"
conda activate lexi
python -m streamlit run app/ui_streamlit.py --server.runOnSave true
