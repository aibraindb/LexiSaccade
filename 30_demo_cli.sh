#!/usr/bin/env bash
set -euo pipefail
# shellcheck disable=SC1091
source "$(conda info --base)/etc/profile.d/conda.sh"
conda activate lexi
cd "$(dirname "$0")/lexi_product"

python -m app.cli extract --pdf samples/sample_statement.pdf --out out.json
python -m app.cli schema --inputs out.json --print
