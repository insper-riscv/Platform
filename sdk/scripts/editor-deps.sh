#!/usr/bin/env bash
# O clangd é instalado só no Dev Container descartável.
set -euo pipefail
state=/tmp/rv32-editor-deps.state

if command -v clangd >/dev/null 2>&1; then
    exit 0
fi

if [[ "${1:-}" == --install ]]; then
    if [[ "$(id -u)" != 0 || ( ! -f /.dockerenv && ! -f /run/.containerenv ) ]]; then
        echo 'A instalação das dependências do editor exige o root do container.' >&2
        exit 1
    fi
    printf 'preparing\n' > "${state}"
    trap 'printf "failed\n" > "${state}"' ERR
    apt-get update -qq
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends clangd
    command -v clangd >/dev/null
    printf 'ready\n' > "${state}"
    exit 0
fi

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
bash "${script_dir}/wait-for-container-tools.sh" "${state}" clangd
if ! command -v clangd >/dev/null 2>&1; then
    echo 'Falta o clangd. Recrie o Dev Container ou instale o clangd.' >&2
    exit 1
fi
