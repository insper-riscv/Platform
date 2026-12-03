#!/usr/bin/env bash
# Instala a extensão do VS Code (repositório insper-riscv/Live) no host de
# extensões do Dev Container. RV32_VSIX aponta um .vsix local.
set -euo pipefail

url=https://raw.githubusercontent.com/insper-riscv/Live/main/install/rv32-development.vsix
agent="${VSCODE_AGENT_FOLDER:-${HOME}/.vscode-server}"
server=
for candidate in "${agent}"/bin/*/bin/code-server \
    "${agent}"/bin/*/*/bin/code-server \
    /vscode/vscode-server/bin/*/*/bin/code-server; do
    if [[ -x "${candidate}" ]]; then
        server="${candidate}"
        break
    fi
done
if [[ -z "${server}" ]]; then
    echo "Sem servidor do VS Code; a extensão está em ${url}"
    exit 0
fi

# postCreate e postAttach podem coincidir.
mkdir -p "${agent}"
exec 9>"${agent}/.rv32-extension-install.lock"
flock --exclusive --timeout 120 9
run=("${server}" --server-data-dir "${agent}" --extensions-dir "${agent}/extensions")
if "${run[@]}" --list-extensions 9>&- 2>/dev/null |
    grep -qx insper-riscv.rv32-development; then
    exit 0
fi
vsix="${RV32_VSIX:-}"
if [[ -z "${vsix}" ]]; then
    vsix="$(mktemp --suffix=.vsix)"
    if ! curl --proto '=https' --tlsv1.2 -fsSL -o "${vsix}" "${url}"; then
        echo "Não foi possível baixar a extensão; instale ${url}" >&2
        exit 0
    fi
fi
"${run[@]}" --install-extension "${vsix}" --force \
    --do-not-include-pack-dependencies 9>&-
