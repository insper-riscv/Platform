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
| `sdk/` | SDK dos programas em [C, C++ e Rust](sdk/README.md), com os drivers dos periféricos |
| `config/` | Configurações de ferramentas que um projeto estende |
| `targets/` | Padrões de um projeto novo para cada alvo |
| `paths.yaml` | Componentes e suas fontes |
| `Common-Components/`, `Core/`, `Memory/`, `Peripherals/` | Submódulos, nas revisões que um projeto novo usa |

## 2. Uso

O `riscv-tools new-project` baixa este repositório e os quatro módulos para a pasta `hardware/` do projeto. As revisões registradas nos submódulos daqui são as do projeto criado.

## 3. Alvo ASIC

`targets/asic-generic.yaml` e `config/asic.yaml` descrevem um projeto sem placa e sem biblioteca de processo, com a BOOT_MEMORY e a FLASH em ROMs de máscara, a RAM em SRAM e o console pela UART em pinos. Um exemplo:

```bash
riscv-tools new-project --new "Meu ASIC" --target asic --peripherals clint,plic,timer,sw,key,display
cd meu-asic/hardware
riscv-tools --root . asic check --platform src/asic/meu-asic/platform.yaml
riscv-tools --root . --config src/asic/meu-asic/config.yaml compile --emit mif
riscv-tools --root . --config src/asic/meu-asic/config.yaml sim
```

O primeiro comando de `riscv-tools --root .` confere a netlist sintetizada e os dois últimos rodam no topo, com os modelos das macros, os programas de `tests/c`. Só a netlist conferida e simulada é dita verificada.

## 4. Licença

O repositório é distribuído sob a [Apache License, Version 2.0](LICENSE). A exceção é a pasta [boards/mkr-vidor-4000](boards/mkr-vidor-4000/README.md), sob a GPL versão 3.

---

Copyright 2026 Insper. Licenciado sob a [Apache License, Version 2.0](LICENSE), com a exceção da seção 4.
