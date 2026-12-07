#!/bin/bash
# Atalho que a CI chama: roda o tool/check.py com o uv.
set -euo pipefail

exec uv run --script "$(dirname "$0")/check.py" "$@"
