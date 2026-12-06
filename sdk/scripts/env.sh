# shellcheck shell=bash
# Biblioteca usada com `source`: define a raiz do SDK (a pasta acima de
# scripts/), põe scripts/ no PATH e define o Python do SDK em RV32_PYTHON.
# Não define as opções do Bash, que são as do script que a carrega.
_rv32_script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
RV32_SDK_ROOT="$(cd -- "${_rv32_script_dir}/.." && pwd)"
export RV32_SDK_ROOT

case ":${PATH}:" in
  *":${RV32_SDK_ROOT}/scripts:"*) ;;
  *) export PATH="${RV32_SDK_ROOT}/scripts:${PATH}" ;;
esac

# O Python do SDK é o do riscv-tools instalado, que traz as bibliotecas usadas.
if [[ -z "${RV32_PYTHON:-}" ]]; then
  _rv32_tools="$(command -v riscv-tools || true)"
  if [[ -z "${_rv32_tools}" ]]; then
    echo "RV32: riscv-tools não encontrado;" \
      "rode dentro da imagem dev_tools." >&2
    return 1
  fi
  RV32_PYTHON="$(head -n 1 "${_rv32_tools}")"
  export RV32_PYTHON="${RV32_PYTHON#\#!}"
  unset _rv32_tools
fi
unset _rv32_script_dir
