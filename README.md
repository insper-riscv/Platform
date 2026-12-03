# Platform

🌐 [Português](README.md) · [English](README.en.md)

Base comum dos projetos do Insper-RISC-V: o que o `riscv-tools` e o PlatformApp leem para criar um projeto.

## 1. Conteúdo

| Pasta ou arquivo | Conteúdo |
| :--- | :--- |
| `boards/` | Placas, pinos, famílias de FPGA, calibração e modos de vídeo |
| `src/soc/`, `src/interconnect/` | SoC e interconector em VHDL-2008 |
| `src/boot/boot_core.S` | Código comum de inicialização |
| `src/simulation/`, `testbench/` | Topo de simulação e testes cocotb |
| `runtime/` | Suporte de execução dos programas em C, com um `stdio.c` por console (`jtag/` e `pinos/`) |
| `config/` | Configurações de ferramentas que um projeto estende |
| `targets/` | Padrões de um projeto novo para cada alvo |
| `paths.yaml` | Componentes e suas fontes |
| `Common-Components/`, `Core/`, `Memory/`, `Peripherals/` | Submódulos, nas revisões que um projeto novo usa |

## 2. Uso

O `riscv-tools new-project` baixa este repositório e os quatro módulos para a pasta `hardware/` do projeto. As revisões registradas nos submódulos daqui são as do projeto criado.

## 3. Licença

O repositório é distribuído sob a [Apache License, Version 2.0](LICENSE). A exceção é a pasta [boards/mkr-vidor-4000](boards/mkr-vidor-4000/README.md), sob a GPL versão 3.

---

Copyright 2026 Insper. Licenciado sob a [Apache License, Version 2.0](LICENSE), com a exceção da seção 3.
