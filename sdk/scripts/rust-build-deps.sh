#!/bin/bash
# O clang e o libclang, que os drivers em Rust usam para gerar as ligações com
# o C. A instalação só acontece com o root do container.
set -euo pipefail

readonly STATE=/tmp/rv32-rust-build-deps.state

# Diz se o clang e o libclang já estão instalados.
# Globais: CLANG_PATH e LIBCLANG_PATH, opcionais.
# Retorno: 0 se os dois existem, diferente de 0 se falta algum.
available() {
  command -v "${CLANG_PATH:-clang}" >/dev/null 2>&1 || return 1
  compgen -G '/usr/lib/llvm-*/lib/libclang*.so*' >/dev/null \
    || compgen -G '/usr/lib/*/libclang*.so*' >/dev/null \
    || [[ -n "${LIBCLANG_PATH:-}" ]]
}

if available; then
  exit 0
fi
if [[ "${1:-}" == --install ]]; then
  if [[ "$(id -u)" != 0
    || (! -f /.dockerenv && ! -f /run/.containerenv) ]]; then
    echo 'A instalação do clang exige o root do container.' >&2
    exit 1
  fi
  apt-get update -qq
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
    --no-install-recommends clang libclang-dev
  available
  exit 0
fi

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
bash "${script_dir}/wait-for-container-tools.sh" "${STATE}" 'clang/libclang'
if available; then
  exit 0
fi
echo 'Os drivers em Rust precisam de clang e libclang.' \
  'Recrie o Dev Container.' >&2
exit 1
