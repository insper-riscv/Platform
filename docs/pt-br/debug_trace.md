# Depuração e Trace no SoC

🌐 [Português](debug_trace.md) · [English](../en/debug_trace.md)

## 1. Depuração

Com `DBG_MODULE` e `ISA_SDEXT`, o SoC liga o Debug Module do `Peripherals` ao hart. A constante `DBG_JTAG` escolhe o transporte.

| `DBG_JTAG` | Caminho até o depurador | Pinos no topo |
| :--- | :--- | :--- |
| `PINS` | Pinos `TCK`, `TMS`, `TDI`, `TRST` e `TDO` | `debug_pins.jtag` da plataforma |
| `VIRTUAL` | Virtual JTAG da FPGA, instância 4, instanciado pelo topo | nenhum |
| `NONE` | Sem transporte | nenhum |

O pedido de reset do depurador (`ndmreset`) reinicia o núcleo, as caches, o interconector, o CLINT, o PLIC, os periféricos do SoC e o trace. O Debug Module fica fora dele, assim como os chips de memória e os periféricos externos do topo.

O depurador só escreve na memória de dados. Um programa que será carregado e depurado é ligado nela, com a memória de dados no barramento.

## 2. Trace

Com `DBG_TRACE`, o SoC instancia o codificador do Core, liga a RHTI do hart a ele e entrega o fluxo ao destino de `DBG_TRACE_SINK`. Quando o codificador pede, o hart para para não perder pacotes.

Cada componente tem uma janela de 4 KiB em `peripherals`, com os registradores da *Trace Control Interface*.

| Janela | Componente | Obrigatória |
| :--- | :--- | :--- |
| `TRACE_ENCODER` | Codificador | Com `DBG_TRACE` |
| `TRACE_FUNNEL` | Funil entre o codificador e o destino | Nunca |
| `TRACE_RAM` | RAM de `DBG_TRACE_RAM_KB` KiB | Destino `RAM` |
| `TRACE_PIB` | Saída nos pinos `TRC_CLK` e `TRC_DATA` | Destino `PIB` |
| `TRACE_ATB` | Ponte para o barramento ATB | Destino `ATB` |

O funil nasce desligado e descarta o fluxo até ser ligado. O `riscv-tools trace configure` o liga quando recebe `--funnel-base`.

## 3. Plataforma de Teste

A pasta `src/test/DEBUG` é o topo modular com as duas memórias no barramento, `Sdext`, quatro gatilhos, JTAG nos pinos e E-Trace para a RAM. O programa dela é carregado pelo GDB na memória de dados e tem partes em C, C++, Rust e Assembly, com um trecho no modo usuário em instruções de 16 bits.

Os relógios do topo de simulação ficam parados enquanto o reset de entrada está ativo. A sessão começa com `monitor reset halt`, que reinicia a lógica com o relógio em andamento.

As pastas `src/test/board/de0-cv-trace` e `src/test/board/de2-115-trace` declaram em `debug_pins` os pinos dos conectores `MIPI20` e `Mictor-38`. O `board generate` aplica a elas as regras da placa e do conector.

## 4. Como Testar

Os comandos rodam na imagem `dev_tools`, na raiz do repositório.

1. Uma sessão do GDB por variante de destino, protocolo e opções do trace.

```bash
python -m testbench.debug_flow
```

2. Os testes de depuração da RISC-V International, repartidos entre os processadores.

```bash
python -m testbench.debug_riscv_tests
```

Cada sessão do primeiro comando faz estas conferências.

| Conferência | Variantes |
| :--- | :--- |
| As respostas do GDB | Todas |
| O caminho decodificado é um trecho do que o hart retirou e chega às linhas marcadas com `// [traced]` | Todas |
| O `etrace-decode` dá o mesmo caminho | `etrace`, `pib`, `atb` e `mictor` |
| O `nexrv` dá o mesmo caminho | As de N-Trace |
| O hart configura, liga, lê e desliga o trace sem o depurador nos registradores | As de destino `RAM` |
| O padrão de calibração chega antes do trace | As de destino `PIB`, com 4 ou 16 pinos |

A variante `etrace-options` liga o preditor de desvios, o cache de destinos e o trace de dados, que o `etrace-decode` não tem.

---

Copyright 2026 Insper. Licenciado sob a [Apache License, Version 2.0](../../LICENSE).
