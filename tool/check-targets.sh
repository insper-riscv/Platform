# shellcheck shell=bash
# Funções do tool/check.sh que rodam a verificação de cada alvo. Biblioteca
# carregada com `source`, depois do check-lib.sh.

# Confere o projeto de cada placa.
check_boards() {
  local board
  for board in "${ROOT}"/boards/*/board.yaml; do
    board=$(basename "$(dirname "${board}")")
    new "${board}" --board "${board}"
  done
}

# Confere o alvo de simulação: hex no sim e mif no spike-run.
check_simulation() {
  local config=src/simulation/sim/config.yaml
  new sim --target simulation
  (
    cd "${WORK}/sim/hardware" || exit 1
    program
    echo "==> simulação"
    riscv-tools --config "${config}" compile --emit hex
    riscv-tools --config "${config}" sim
    riscv-tools --config "${config}" compile --emit mif
    riscv-tools --config "${config}" spike-run
  )
}

# Confere o alvo ASIC: o programa no sim e o asic check.
check_asic() {
  local config=src/asic/asic/config.yaml
  new asic --target asic
  (
    cd "${WORK}/asic/hardware" || exit 1
    program
    echo "==> asic"
    riscv-tools --config "${config}" compile --emit mif
    riscv-tools --config "${config}" sim
    riscv-tools --root . asic check --platform src/asic/asic/platform.yaml
  )
}

# Roda os testes do SDK e os programas em C, C++ e Rust.
check_sdk() {
  local python
  new sdk --target simulation --peripherals clint,plic,timer,sw,key,display
  # O SDK usa o Python do riscv-tools, que tem o pytest.
  echo "==> sdk: testes"
  python=$(head -n 1 "$(command -v riscv-tools)")
  (cd "${ROOT}" && PYTHONPATH=sdk PYTHONDONTWRITEBYTECODE=1 \
    "${python#\#!}" -m pytest -q -p no:cacheprovider sdk/tests)
  app sdk c spike simulate
  app sdk cpp spike simulate
  app de0-cv c build
  if command -v cargo >/dev/null && command -v clang >/dev/null; then
    app sdk rust spike simulate
  else
    echo "==> sdk: rust não conferido, faltam cargo e clang"
  fi
}
