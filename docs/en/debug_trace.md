# Debug and Trace in the SoC

🌐 [Português](../pt-br/debug_trace.md) · [English](debug_trace.md)

## 1. Debug

With `DBG_MODULE` and `ISA_SDEXT`, the SoC connects the Debug Module of `Peripherals` to the hart. The `DBG_JTAG` constant picks the transport.

| `DBG_JTAG` | Path to the debugger | Pins of the top |
| :--- | :--- | :--- |
| `PINS` | Pins `TCK`, `TMS`, `TDI`, `TRST` and `TDO` | `debug_pins.jtag` of the platform |
| `VIRTUAL` | Virtual JTAG of the FPGA, instance 4, instantiated by the top | none |
| `NONE` | No transport | none |

The reset the debugger asks for (`ndmreset`) restarts the core, the caches, the interconnect, the CLINT, the PLIC, the SoC peripherals and the trace. The Debug Module stays out of it, as do the memory chips and the external peripherals of the top.

The debugger only writes to the data memory. A program that is going to be loaded and debugged is linked there, with the data memory on the bus.

## 2. Trace

With `DBG_TRACE`, the SoC instantiates the encoder of the Core, connects the RHTI of the hart to it and hands the stream to the sink of `DBG_TRACE_SINK`. When the encoder asks, the hart stalls so that no packet is lost.

Each component has a 4 KiB window in `peripherals`, with the registers of the *Trace Control Interface*.

| Window | Component | Required |
| :--- | :--- | :--- |
| `TRACE_ENCODER` | Encoder | With `DBG_TRACE` |
| `TRACE_FUNNEL` | Funnel between the encoder and the sink | Never |
| `TRACE_RAM` | RAM of `DBG_TRACE_RAM_KB` KiB | `RAM` sink |
| `TRACE_PIB` | Output on the `TRC_CLK` and `TRC_DATA` pins | `PIB` sink |
| `TRACE_ATB` | Bridge to the ATB bus | `ATB` sink |

The funnel starts off and drops the stream until it is turned on. `riscv-tools trace configure` turns it on when it gets `--funnel-base`.

## 3. Test Platform

The folder `src/test/DEBUG` is the modular top with both memories on the bus, `Sdext`, four triggers, JTAG on the pins and E-Trace to the RAM. GDB loads its program into the data memory.

The clocks of the simulation top stop while the reset input is active. The session starts with `monitor reset halt`, which resets the logic with the clock running.

## 4. How to Test

The commands run in the `dev_tools` image, at the root of the repository.

1. A GDB session with the trace checked against the retired instructions, in every variant of sink and protocol.

```bash
python -m testbench.debug_flow
```

2. The debug tests of RISC-V International.

```bash
python -m testbench.debug_riscv_tests
```

---

Copyright 2026 Insper. Licensed under the [Apache License, Version 2.0](../../LICENSE).
