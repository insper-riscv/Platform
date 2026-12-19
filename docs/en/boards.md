# Board Files

🌐 [Português](../pt-br/boards.md) · [English](boards.md)

## 1. Files

Each `boards/<board>/` folder has three files.

| File | Fields |
| :--- | :--- |
| `board.yaml` | `board` (the folder name), `name`, `family` (a file of `boards/families/`), `device`, `speed_grade`, `target_level`, `jtag` (cable and chain with the IDCODE of each device), `resources` (logic, block RAM, multipliers, PLLs and pins), `clocks` (inputs, reference and reset), `io` (I/O roles such as `leds`, `switches`, `keys`, `display` and `gpio`, with the signals and the polarity), `memories` (the SDRAM, on the boards that have it), `buses` (pin roles of the external peripherals, such as `ps2`, `sd` and `i2c`), `connectors` (the headers that take each trace connector, in section 2), `console`, `pins` (the pin file) and `notes` |
| `defaults.yaml` | `board` and `memory`, with `instructions` and `data`, each with `type` (`emulated` or `sdram`) and `size`, which are the memories of a new project on the board |
| `pins.yaml` | `board`, `device`, `signals` (per signal: `name`, `pin`, `io_standard`, `direction`, `source`, `confirmed` and, on some, `note`), and, on some boards, `conflicts` (pins with more than one signal) and `notes` |

The `confirmed` field of a pin is `manual` (read from the board manual), `repo` (read from the `.qsf` of the source repository) or `inferred` (deduced from a third-party source). The `boards/mkr-vidor-4000/` folder is distributed under the GPL version 3, described in its README.

## 2. Trace Connectors

No board has a `MIPI20` or a `Mictor-38`, so the trace on pins uses an adapter board. The `connectors` section says which header takes it, and the platform chooses the signal of each pin in `debug_pins`.

| Board | `MIPI20` | `MICTOR38` |
| :--- | :--- | :--- |
| `de0-cv` | `GPIO_0` or `GPIO_1` | none |
| `de2-115` | `GPIO` | `HSMC` |

## 3. Other Files

The other files in `boards/` are read by `riscv-tools` together with those of the board.

| File | Contents |
| :--- | :--- |
| `families/<family>.yaml` | FPGA family data (`quartus_family`, `logic_unit`, `pll`, `block_ram`, `memory_ip`, `virtual_jtag`, `onchip_flash`, `fmax` and `calibration`) and, on some families, `slew_rate` and `qsf` |
| `calibration/` | Measurements of the fit estimator for each family, with the profiles in `profiles/`, the raw measurements in `raw/` and the check of the estimator on other boards in `verification/` |
| `video-modes.yaml` | Video modes in `modes`, each with `pixel_clock_mhz`, `horizontal` and `vertical` (`total`, `sync`, `back_porch`, `visible`, `front_porch` and `polarity`) and `source` |

---

Copyright 2026 Insper. Licensed under the [Apache License, Version 2.0](../../LICENSE).
