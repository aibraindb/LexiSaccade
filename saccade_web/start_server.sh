#!/usr/bin/env bash
set -euo pipefail
PORT=${1:-8088}
echo "Serving on http://localhost:$PORT"
python3 -m http.server "$PORT"
