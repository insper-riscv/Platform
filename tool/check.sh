#!/bin/bash
# Cria projetos a partir deste checkout, com os submódulos que ele fixa, e
# confere cada alvo. Roda na imagem dev_tools, na raiz do repositório:
#   tool/check.sh
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
readonly ROOT
readonly -a MODULES=(Common-Components Core Memory Peripherals)

# shellcheck source=check-lib.sh
source "${ROOT}/tool/check-lib.sh"
# shellcheck source=check-targets.sh
source "${ROOT}/tool/check-targets.sh"

# Confere que os submódulos estão baixados e roda a verificação de cada alvo.
main() {
  local module
  for module in "${MODULES[@]}"; do
    if [[ ! -f "${ROOT}/${module}/paths.yaml" ]]; then
      echo "falta o submódulo ${module}: git submodule update --init" >&2
      exit 1
    fi
  done
  WORK=$(mktemp -d)
  trap 'rm -rf "${WORK}"' EXIT

  check_boards
  check_simulation
  check_asic
  check_sdk
  echo "==> tudo passou"
}

main "$@"
