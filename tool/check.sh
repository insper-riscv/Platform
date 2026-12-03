#!/usr/bin/env bash
# Cria projetos a partir deste checkout, com os submódulos que ele fixa, e
# confere cada alvo. Roda na imagem dev_tools, na raiz do repositório:
#   tool/check.sh
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
modules=(Common-Components Core Memory Peripherals)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

for module in "${modules[@]}"; do
    if [ ! -f "$root/$module/paths.yaml" ]; then
        echo "falta o submódulo $module: git submodule update --init" >&2
        exit 1
    fi
done

# Copia o espaço de trabalho de um projeto: a Platform e os módulos lado a
# lado, sem o histórico do git.
workspace() {
    mkdir -p "$1/Platform"
    tar -C "$root" --exclude=.git "${modules[@]/#/--exclude=./}" -cf - . |
        tar -C "$1/Platform" -xf -
    for module in "${modules[@]}"; do
        mkdir -p "$1/$module"
        tar -C "$root/$module" --exclude=.git -cf - . | tar -C "$1/$module" -xf -
    done
    # O Tools tira os repositórios do .gitmodules do espaço de trabalho.
    for module in Platform "${modules[@]}"; do
        printf '[submodule "%s"]\n\tpath = %s\n\turl = %s/%s.git\n' \
            "$module" "$module" https://github.com/insper-riscv "$module"
    done >"$1/.gitmodules"
}

# new <nome> <argumentos do new-project>
new() {
    local name=$1
    shift
    echo "==> new-project $name"
    workspace "$work/$name/hardware"
    riscv-tools new-project --new "$name" --repo "$work/$name/hardware" \
        --dir "$work/$name" "$@" >"$work/$name.log" 2>&1 ||
        { cat "$work/$name.log"; return 1; }
}

program() {
    mkdir -p tests/c/ola
    printf '%s\n' '#include <stdio.h>' 'int main(void) {' \
        '    printf("ola\n");' '    return 0;' '}' >tests/c/ola/src.c
}

for board in "$root"/boards/*/board.yaml; do
    board=$(basename "$(dirname "$board")")
    new "$board" --board "$board"
done

new sim --target simulation
(
    cd "$work/sim/hardware"
    program
    config=src/simulation/sim/config.yaml
    echo "==> simulação"
    riscv-tools --config "$config" compile --emit hex
    riscv-tools --config "$config" sim
    riscv-tools --config "$config" compile --emit mif
    riscv-tools --config "$config" spike-run
)

new asic --target asic
(
    cd "$work/asic/hardware"
    program
    config=src/asic/asic/config.yaml
    echo "==> asic"
    riscv-tools --config "$config" compile --emit mif
    riscv-tools --config "$config" sim
    riscv-tools --root . asic check --platform src/asic/asic/platform.yaml
)

echo "==> tudo passou"
