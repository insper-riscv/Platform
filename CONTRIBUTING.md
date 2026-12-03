# Guia de Contribuição

🌐 [Português](CONTRIBUTING.md) · [English](CONTRIBUTING.en.md)

## 1. Regras

1. O VHDL segue a norma IEEE 1076-2008 e as convenções do `CONTRIBUTING.md` do Insper-RISC-V.
2. O `Platform` é a única fonte destes arquivos. Os quatro módulos são editados nos repositórios deles, e aqui só muda a revisão do submódulo.
3. O caminho `src/boot/boot_core.S` é fixo, porque o código gerado nos projetos o inclui.
4. Os submódulos usam URL `https`.

## 2. Verificação

Antes de abrir um PR, rode na `dev_tools`, na raiz do repositório e com os submódulos inicializados:

```bash
git submodule update --init
docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -v "$PWD":/w -w /w \
  ghcr.io/insper-riscv/dev_tools:latest bash tool/check.sh
```

| Conferência | O que passa |
| :--- | :--- |
| Placas | `new-project` em cada pasta de `boards/` |
| Simulação | `new-project`, um programa em C no `sim` e no `spike-run` |
| ASIC | `new-project`, o programa no `sim` e `asic check` |
| SDK | Testes do SDK, um programa em C e um em C++ no `spike` e no `sim`, e a compilação de um numa placa |

Nenhuma conferência usa o Quartus nem uma placa. O workflow `check` roda o mesmo script em todo Pull Request.

## 3. Pull Requests

Um assunto por PR, sempre para a `main`, com commits assinados.

---

Copyright 2026 Insper. Licenciado sob a [Apache License, Version 2.0](LICENSE).
