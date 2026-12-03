# Programa em C

🌐 [Português](README.md) · [English](README.en.md)

## 1. Passos

Na pasta `hardware/` do projeto, dentro da `dev_tools`. Troque `<config>` pelo `config.yaml` da plataforma, como `src/simulation/meu-projeto/config.yaml`.

1. Copie o modelo:

```bash
mkdir -p tests/c/meu-programa
cp Platform/sdk/c/template/src.c tests/c/meu-programa/
```

2. Compile e confira no Spike:

```bash
riscv-tools --config <config> compile --emit mif --only meu-programa
riscv-tools --config <config> spike-run --only meu-programa
```

3. Num projeto de simulação, rode no VHDL:

```bash
riscv-tools --config <config> compile --emit hex --only meu-programa
riscv-tools --config <config> sim --only meu-programa
```

---

Copyright 2026 Insper. Licenciado sob a [Apache License, Version 2.0](../../LICENSE).
