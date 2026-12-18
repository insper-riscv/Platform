#!/bin/bash
# Primeiro passo do Dev Container, como o usuário `dev`.
set -euo pipefail

readonly RUST_DEPS_STATE=/tmp/rv32-rust-build-deps.state

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
project_root="${1:-${RV32_PROJECT_ROOT:-$PWD}}"
manifest="${project_root}/rv32.toml"

if [[ ! -f "${manifest}" ]]; then
  echo "Falta ${manifest}" >&2
  exit 1
fi

bash "${script_dir}/wait-for-container-tools.sh" \
  "${RUST_DEPS_STATE}" 'o ambiente'

if grep -Eq '^[[:space:]]*language[[:space:]]*=[[:space:]]*"rust"' \
  "${manifest}"; then
  export PATH="${HOME}/.cargo/bin:${PATH}"
  if ! command -v rustup >/dev/null 2>&1; then
    echo "Instalando o Rust (só no primeiro programa em Rust)..."
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs \
      | sh -s -- -y --profile minimal --default-toolchain stable
  fi
  # Com o libs-build, o core é gerado sob demanda, sem alvos do rustup.
  if ! command -v libs-build >/dev/null 2>&1; then
    rustup target add riscv32i-unknown-none-elf riscv32im-unknown-none-elf
  fi
  rustup component add rust-src rust-analyzer
  bash "${script_dir}/rust-build-deps.sh"
fi

bash "${script_dir}/editor-deps.sh"
bash "${script_dir}/install-vscode-extension.sh"
exec "${script_dir}/rv32-project" --project "${project_root}" setup
