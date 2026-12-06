# shellcheck shell=bash
# Funções do tool/check.sh que criam os projetos a partir deste checkout e
# rodam comandos neles. Biblioteca carregada com `source`.
# Globais usadas: ROOT (raiz do repositório), MODULES (submódulos) e WORK
# (pasta temporária dos projetos).

# Copia o espaço de trabalho de um projeto: a Platform e os módulos lado a
# lado, sem o histórico do git.
# Argumentos: pasta do espaço de trabalho.
workspace() {
  local module
  mkdir -p "$1/Platform"
  tar -C "${ROOT}" --exclude=.git "${MODULES[@]/#/--exclude=./}" -cf - . \
    | tar -C "$1/Platform" -xf -
  for module in "${MODULES[@]}"; do
    mkdir -p "$1/${module}"
    tar -C "${ROOT}/${module}" --exclude=.git -cf - . \
      | tar -C "$1/${module}" -xf -
  done
  # O Tools tira os repositórios do .gitmodules do espaço de trabalho.
  for module in Platform "${MODULES[@]}"; do
    printf '[submodule "%s"]\n\tpath = %s\n\turl = %s/%s.git\n' \
      "${module}" "${module}" https://github.com/insper-riscv "${module}"
  done >"$1/.gitmodules"
}

# Cria um projeto com o new-project.
# Argumentos: nome do projeto e as opções do new-project.
# Saída: o log do new-project, só quando ele falha.
# Retorno: o do new-project.
new() {
  local name=$1
  shift
  echo "==> new-project ${name}"
  workspace "${WORK}/${name}/hardware"
  riscv-tools new-project --new "${name}" --repo "${WORK}/${name}/hardware" \
    --dir "${WORK}/${name}" "$@" >"${WORK}/${name}.log" 2>&1 || {
    cat "${WORK}/${name}.log"
    return 1
  }
}

# Escreve o programa em C que os alvos compilam, na pasta atual.
program() {
  mkdir -p tests/c/ola
  printf '%s\n' '#include <stdio.h>' 'int main(void) {' \
    '    printf("ola\n");' '    return 0;' '}' >tests/c/ola/src.c
}

# Cria um programa do SDK e roda comandos do rv32-project nele.
# Argumentos: projeto, linguagem e os comandos.
# Saída: o log do comando, só quando ele falha.
# Retorno: o do primeiro comando que falha.
app() {
  local project=${WORK}/$1 language=$2 sdk command
  sdk=${project}/hardware/Platform/sdk/scripts
  shift 2
  "${sdk}/rv32-new" "${language}" "${project}/apps/${language}"
  for command in "$@"; do
    echo "==> sdk: ${language} ${command}"
    "${sdk}/rv32-project" --project "${project}/apps/${language}" --debug \
      "${command}" >"${WORK}/sdk.log" 2>&1 || {
      cat "${WORK}/sdk.log"
      return 1
    }
  done
}
