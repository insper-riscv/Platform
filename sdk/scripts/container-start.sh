#!/usr/bin/env bash
# Substitui o comando do Dev Container: instala, como root, o que o editor usa.
set -euo pipefail
state=/tmp/rv32-rust-build-deps.state
printf 'preparing\n' > "${state}"
trap 'printf "failed\n" > "${state}"' ERR

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
project_root="${RV32_PROJECT_ROOT:-$PWD}"
bash "${script_dir}/editor-deps.sh" --install
if grep -Eq '^[[:space:]]*language[[:space:]]*=[[:space:]]*"rust"' \
    "${project_root}/rv32.toml" 2>/dev/null; then
    bash "${script_dir}/rust-build-deps.sh" --install
fi
# Os volumes do Rust nascem do root; o editor usa o `dev`.
if id dev >/dev/null 2>&1; then
    install -d -o dev -g "$(id -gn dev)" /home/dev/.rustup /home/dev/.cargo
fi
printf 'ready\n' > "${state}"
exec sleep infinity
