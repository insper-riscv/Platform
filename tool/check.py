#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.14"
# dependencies = []
# ///
"""Cria projetos a partir deste checkout e confere cada alvo.

Roda na imagem `dev_tools`, na raiz do repositório e com os
submódulos baixados: `tool/check.py`, ou só uma parte, com `targets` ou
`debug`. Cada projeto nasce de uma cópia
do Platform e dos quatro módulos lado a lado, sem o histórico do git,
como o `new-project` os encontra.
"""

import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from collections.abc import Sequence
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MODULES = ("Common-Components", "Core", "Memory", "Peripherals")
ORGANIZATION = "https://github.com/insper-riscv"
SDK_PERIPHERALS = "clint,plic,timer,switches,keys,display"
PROGRAM = (
    "#include <stdio.h>",
    "int main(void) {",
    '    printf("ola\\n");',
    "    return 0;",
    "}",
)
TEST_PLATFORMS = ROOT / "src" / "test"
MODULAR = "src/test/modular"
# Componentes de cuja ordem de fontes sai a lista `vhdl_sources` de cada
# configuração de simulação de src/test.
SOURCE_LISTS = {
    "internal-mem/config.yaml": ("internal_mem_sim_top",),
    "internal-mem/config.fpga-sim.yaml": ("pll_sim", "core_fpga_test"),
    "modular/config.yaml": ("modular_map", "modular_sim_top"),
    "DEBUG/config.yaml": ("debug_map", "modular_sim_top"),
    "board/de0-cv/config.yaml": ("de0_cv_sim_top",),
    "board/de0-cv-emulated/config.yaml": ("de0_cv_emulated_sim_top",),
    "board/fpga-integrated/config.yaml": (
        "fpga_integrated_map",
        "modular_sim_top",
    ),
    "board/fpga-external-instruction/config.yaml": (
        "fpga_external_instruction_map",
        "modular_sim_top",
    ),
    "board/fpga-external/config.yaml": (
        "fpga_external_map",
        "modular_sim_top",
    ),
}
# Os projetos do Quartus escritos à mão e os componentes de cuja ordem
# de fontes sai a lista de arquivos deles.
PROJECT_LISTS = {
    "internal-mem/quartus/core_fpga_test.qsf": ("pll_ip", "core_fpga_test"),
}
# Combinação de memórias de cada variante da plataforma modular, na
# ordem instr, data, icache e dcache.
VARIANTS = {
    "rom_bridge": ("external", "internal", "off", "off"),
    "ram_direct": ("internal", "external", "off", "off"),
    "bridge_direct": ("external", "external", "off", "off"),
    "bridge_dcache": ("external", "external", "off", "on"),
    "icache_direct": ("external", "external", "on", "off"),
    "bridge_caches": ("external", "external", "on", "on"),
}
# Núcleo com todas as extensões da Fase 1 ligadas no SoC (o perfil
# MC200-32 e as opcionais) e, para cada variante, os parâmetros dele.
PHASE1_EXTENSIONS = (
    "M, Zicclsm, Zifencei, Zicsr, Zicntr, Zihpm, Ztso, Interrupts, "
    "AccessFaults, Zba, Zbb, Zbs, Zbc, Zbkb, Zbkc, Zbkx, C, Zca, Zcb, "
    "Zcmp, Zcmt, Zcmop, Zilsd, Zclsd, Zimop, Zicond, U, Smrnmi, Smepmp"
)
PHASE1_CORES = {
    "iter": "PRIV_PMP_ENTRIES: 16, MUL_IMPL: ASIC_ITER, MUL_RADIX: 4, "
    "DIV_RADIX: 4",
    "tree": "PRIV_PMP_ENTRIES: 64, MUL_IMPL: ASIC_TREE, MUL_STAGES: 3",
    "synth": "PRIV_PMP_ENTRIES: 16, MUL_IMPL: ASIC_SYNTH, MUL_STAGES: 1",
    "dsp": "PRIV_PMP_ENTRIES: 16",
}
# A variante que roda também com as memórias externas atrás de cache.
PHASE1_CACHED = "dsp"
PHASE1_MEMORY = "instr=ext,data=ext,icache=on,dcache=on"
# O programa confere os próprios resultados com as mesmas contas feitas
# na compilação e devolve o número da primeira que falha.
PHASE1_PROGRAM = (
    "// RV32_EXT: M,Zba,Zbb,Zbs,Zbc,Zbkb,Zbkc,Zbkx,C,Zcb,Zcmp,Zcmt,Zcmop,"
    "Zilsd,Zclsd,Zicond,Zicsr,Zifencei",
    "#include <stdint.h>",
    "#include <stdio.h>",
    "#define A 0x12345678u",
    "#define B 0x0000ABCDu",
    "#define C (-98765)",
    "#define D 321",
    "#define W 0x0123456789ABCDEFull",
    "#define ROTATE(x) (((x) << 7) | ((x) >> 25))",
    "static volatile uint32_t va = A, vb = B;",
    "static volatile int32_t vc = C, vd = D;",
    "static volatile uint64_t source = W, copy;",
    "static __attribute__((noinline)) uint32_t mix(uint32_t x, uint32_t y)",
    "{",
    '    printf("x\\n");',
    "    return (x & ~y) ^ ROTATE(x);",
    "}",
    "int main(void)",
    "{",
    "    if (va * vb != A * B) return 1;",
    "    if ((uint64_t)va * vb != (uint64_t)A * B) return 2;",
    "    if (vc / vd != C / D || vc % vd != C % D) return 3;",
    "    if (__builtin_clz(vb) != __builtin_clz(B)) return 4;",
    "    if (__builtin_popcount(va) != __builtin_popcount(A)) return 5;",
    "    if (__builtin_bswap32(va) != __builtin_bswap32(A)) return 6;",
    "    if (mix(va, vb) != ((A & ~B) ^ ROTATE(A))) return 7;",
    "    copy = source;",
    "    if (copy != W) return 8;",
    '    printf("ola\\n");',
    "    return 0;",
    "}",
)
# Plataforma simulada com um endereço de 15 bits: o mapa inteiro cabe
# em 32 KiB.
NARROW_MAP = """address_bits: 15
profiles: ../../../Core/profiles/matrix.yaml
memory:
  boot: {base: 0x0000, size: 4K}
  instructions:
    - {type: onchip, base: 0x1000, size: 12K, on_bus: false}
  data:
    - {type: onchip, base: 0x4000, size: 8K, on_bus: false}
reserved:
  stdout:   {base: 0x5BE0, size: 1K+8}
  tohost:   {base: 0x5FE8, size: 8}
  fromhost: {base: 0x5FF0, size: 8}
boot: {entry: 0x1000, wait_restart: 0x0100}
strict_periph: true
console: jtag
peripherals:
  UART: {base: 0x7000, size: 1K}
"""
# Plataformas de src/test que são compiladas e simuladas no layout de um
# projeto que monta o Platform como submódulo.
SIMULATED = ("modular", "internal-mem", "board/de0-cv")
# Cada plataforma de src/test com um `runs.json` é uma categoria. O
# programa roda em cada execução dele e lê uma palavra de cada janela de
# periférico. Onde há interrupções, o SoC tem o CLINT e o PLIC, e o
# programa também escreve e relê a prioridade de uma fonte do PLIC e
# espera o mtime do CLINT andar.
CATEGORY_HEAD = (
    "#include <stdint.h>",
    "#include <stdio.h>",
    "#define REG(address) (*(volatile uint32_t *)(address))",
    "int main(void)",
    "{",
)
CATEGORY_INTERRUPTS = (
    "    REG(0xF0000004u) = 5u;",
    "    if (REG(0xF0000004u) != 5u) return 1;",
    "    uint32_t before = REG(0xE000BFF8u);",
    "    for (volatile int i = 0; i < 16; i++) {}",
    "    if (REG(0xE000BFF8u) == before) return 2;",
)
CATEGORY_TAIL = (
    "    (void)REG(0x80000000u);",
    "    (void)REG(0x90000000u);",
    "    (void)REG(0xA0000000u);",
    "    (void)REG(0xB0000000u);",
    "    (void)REG(0xC0000000u);",
    "    (void)REG(0xD0000000u);",
    '    printf("ola\\n");',
    "    return 0;",
    "}",
)
# Extensões que um perfil de `runs.json` acrescenta à plataforma.
ADDED_BY_RUN = ("zicclsm", "zifencei")
# Plataformas cujos pinos de depuração e de trace o `board generate`
# confere com as regras da placa e do conector.
TRACE_PLATFORMS = ("de0-cv-trace", "de2-115-trace")
# As partes do script: os alvos e o SDK, e a depuração com o trace.
GROUPS = ("targets", "debug")


class CheckError(Exception):
    """Falha de uma conferência, com o código de saída do script."""

    def __init__(self, code: int) -> None:
        """Guarde o código de saída.

        Parameters
        ----------
        code : int
            Código de saída do comando que falhou.
        """
        super().__init__(code)
        self.code = code


def run(
    command: Sequence[str | Path],
    cwd: Path | None = None,
    log: Path | None = None,
    env: dict[str, str] | None = None,
) -> None:
    """Rode um comando e levante `CheckError` se ele falhar.

    Parameters
    ----------
    command : sequence of str or Path
        O comando e os argumentos.
    cwd : Path, optional
        Pasta de trabalho, por padrão a atual.
    log : Path, optional
        Arquivo que recebe a saída; ela só aparece na tela se o comando
        falhar. Sem ele, a saída vai direto para a tela.
    env : dict of {str: str}, optional
        Variáveis acrescentadas ao ambiente.

    Raises
    ------
    CheckError
        Se o comando termina com código diferente de zero.
    """
    full_env = {**os.environ, **(env or {})}
    if log is None:
        result = subprocess.run(command, cwd=cwd, env=full_env, check=False)
    else:
        with log.open("wb") as handle:
            result = subprocess.run(
                command,
                cwd=cwd,
                env=full_env,
                stdout=handle,
                stderr=subprocess.STDOUT,
                check=False,
            )
        if result.returncode != 0:
            sys.stdout.write(log.read_text(errors="replace"))
    if result.returncode != 0:
        raise CheckError(result.returncode)


def ignore_git(_folder: str, names: list[str]) -> list[str]:
    """Devolva os nomes `.git` de uma pasta, para o `copytree` pular.

    Parameters
    ----------
    _folder : str
        A pasta copiada, que não é usada.
    names : list of str
        Os nomes dentro dela.

    Returns
    -------
    list of str
        Os nomes que o `copytree` deve ignorar.
    """
    return [name for name in names if name == ".git"]


def workspace(folder: Path) -> None:
    """Reproduza o espaço de trabalho de um projeto na pasta dada.

    A Platform e os módulos ficam lado a lado, sem o histórico do
    git, e o `.gitmodules` lista os cinco repositórios, porque o
    Tools os tira dele.

    Parameters
    ----------
    folder : Path
        Pasta `hardware/` do projeto.
    """
    platform = folder / "Platform"
    shutil.copytree(
        ROOT,
        platform,
        ignore=lambda src, names: [
            name
            for name in names
            if name == ".git" or (Path(src) == ROOT and name in MODULES)
        ],
    )
    for module in MODULES:
        shutil.copytree(ROOT / module, folder / module, ignore=ignore_git)
    lines = [
        f'[submodule "{module}"]\n\tpath = {module}\n'
        f"\turl = {ORGANIZATION}/{module}.git\n"
        for module in ("Platform", *MODULES)
    ]
    (folder / ".gitmodules").write_text("".join(lines))


def new(work: Path, name: str, *options: str) -> None:
    """Crie um projeto com o `new-project`.

    Parameters
    ----------
    work : Path
        Pasta temporária dos projetos.
    name : str
        Nome do projeto.
    *options : str
        Opções do `new-project`.
    """
    print(f"==> new-project {name}", flush=True)
    hardware = work / name / "hardware"
    workspace(hardware)
    run(
        [
            "riscv-tools",
            "new-project",
            "--new",
            name,
            "--repo",
            hardware,
            "--dir",
            work / name,
            *options,
        ],
        log=work / f"{name}.log",
    )


def write_program(folder: Path, lines: Sequence[str] = PROGRAM) -> None:
    """Escreva o programa em C que os alvos compilam.

    Parameters
    ----------
    folder : Path
        Pasta do projeto, onde fica `tests/c/ola/src.c`.
    lines : sequence of str, optional
        As linhas do programa, por padrão as que escrevem `ola`.
    """
    target = folder / "tests" / "c" / "ola"
    target.mkdir(parents=True, exist_ok=True)
    (target / "src.c").write_text("\n".join(lines) + "\n")


def app(work: Path, project: str, language: str, *commands: str) -> None:
    """Crie um programa do SDK e rode comandos do `rv32-project` nele.

    Parameters
    ----------
    work : Path
        Pasta temporária dos projetos.
    project : str
        Nome do projeto que recebe o programa.
    language : str
        `c`, `cpp` ou `rust`.
    *commands : str
        Comandos do `rv32-project`, na ordem.
    """
    folder = work / project
    scripts = folder / "hardware" / "Platform" / "sdk" / "scripts"
    program = folder / "apps" / language
    run([scripts / "rv32-new", language, program])
    for command in commands:
        print(f"==> sdk: {language} {command}", flush=True)
        run(
            [
                scripts / "rv32-project",
                "--project",
                program,
                "--debug",
                command,
            ],
            log=work / "sdk.log",
        )


def check_extensions() -> None:
    """Confira o que o repositório tira da tabela de extensões."""
    print("==> extensões", flush=True)
    run(["riscv-tools", "--root", ".", "extensions"], cwd=ROOT)


def check_boards(work: Path) -> None:
    """Confira o projeto de cada placa de `boards/`.

    Parameters
    ----------
    work : Path
        Pasta temporária dos projetos.
    """
    for board in sorted((ROOT / "boards").glob("*/board.yaml")):
        new(work, board.parent.name, "--board", board.parent.name)


def check_simulation(work: Path) -> None:
    """Confira o alvo de simulação: hex no `sim` e mif no `spike-run`.

    O `sim` roda com a memória de dados dentro do núcleo e, depois, no
    chip externo, sem cache e com a cache de dados.

    Parameters
    ----------
    work : Path
        Pasta temporária dos projetos.
    """
    new(work, "sim", "--target", "simulation")
    folder = work / "sim" / "hardware"
    write_program(folder)
    config = "src/simulation/sim/config.yaml"
    print("==> simulação", flush=True)
    for step in (
        ("compile", "--emit", "hex"),
        ("sim",),
        ("compile", "--emit", "mif"),
        ("spike-run",),
    ):
        run(["riscv-tools", "--config", config, *step], cwd=folder)
    for memory in ("data=ext", "data=ext,dcache=on"):
        print(f"==> simulação: --memory {memory}", flush=True)
        for step in (("compile", "--emit", "hex"), ("sim",)):
            run(
                [
                    "riscv-tools",
                    "--memory",
                    memory,
                    "--config",
                    config,
                    *step,
                ],
                cwd=folder,
            )


def simulate(folder: Path, config: str, *options: str) -> None:
    """Gere o mapa de um projeto simulado, compile e simule.

    Parameters
    ----------
    folder : Path
        Pasta `hardware/` do projeto.
    config : str
        O `config.yaml`, ao lado do `platform.yaml`.
    *options : str
        Opções globais do `riscv-tools`, antes do subcomando.

    Raises
    ------
    CheckError
        Se um dos comandos falha, inclusive se o programa devolve um
        valor diferente de zero.
    """
    platform = str(Path(config).with_name("platform.yaml"))
    run(
        [
            "riscv-tools",
            "--root",
            ".",
            "generate-memory-map",
            "--platform",
            platform,
        ],
        cwd=folder,
        log=folder / "map.log",
    )
    for step in (("compile", "--emit", "hex"), ("sim",)):
        run(
            ["riscv-tools", *options, "--config", config, *step],
            cwd=folder,
            log=folder / "sim.log",
        )


def rewrite(platform: Path, start: str, end: str, block: str) -> None:
    """Troque um trecho de um `platform.yaml` gerado.

    Parameters
    ----------
    platform : Path
        O arquivo.
    start : str
        Início da primeira linha do trecho.
    end : str
        Início da primeira linha depois dele.
    block : str
        O texto novo, terminado em quebra de linha.

    Raises
    ------
    CheckError
        Se o arquivo não tem o trecho.
    """
    text = platform.read_text(encoding="utf-8")
    pattern = rf"^{start}.*?(?=^{end})"
    text, count = re.subn(
        pattern, lambda _: block, text, count=1, flags=re.M | re.S
    )
    if count != 1:
        fail(f"{platform.name}: trecho {start} não encontrado")
    platform.write_text(text, encoding="utf-8")


def check_phase1(work: Path) -> None:
    """Confira o SoC com as extensões da Fase 1 e cada variante de `M`.

    Parameters
    ----------
    work : Path
        Pasta temporária dos projetos.
    """
    new(
        work,
        "fase1",
        "--target",
        "simulation",
        "--peripherals",
        "uart,clint,plic",
    )
    folder = work / "fase1" / "hardware"
    write_program(folder, PHASE1_PROGRAM)
    config = "src/simulation/fase1/config.yaml"
    platform = folder / "src/simulation/fase1/platform.yaml"
    for name, parameters in PHASE1_CORES.items():
        print(f"==> fase 1: {name}", flush=True)
        rewrite(
            platform,
            "core:",
            "profiles:",
            "core:\n  xlen: 32\n  base: I\n  riscv_profile: MC200-32\n"
            f"  extensions: [{PHASE1_EXTENSIONS}]\n"
            f"  parameters: {{{parameters}}}\n",
        )
        simulate(folder, config)
        if name == PHASE1_CACHED:
            print(f"==> fase 1: {name}, --memory {PHASE1_MEMORY}", flush=True)
            simulate(folder, config, "--memory", PHASE1_MEMORY)


def check_narrow_address(work: Path) -> None:
    """Confira o SoC com um endereço de 15 bits.

    Parameters
    ----------
    work : Path
        Pasta temporária dos projetos.
    """
    new(work, "estreito", "--target", "simulation")
    folder = work / "estreito" / "hardware"
    write_program(folder)
    platform = folder / "src/simulation/estreito/platform.yaml"
    print("==> fase 1: ADDR_BITS de 15 bits", flush=True)
    rewrite(
        platform,
        "core:",
        "profiles:",
        "core:\n  xlen: 32\n  base: I\n"
        "  extensions: [M, Zicsr, Zicclsm, Zifencei, AccessFaults]\n",
    )
    rewrite(platform, "profiles:", "generate:", NARROW_MAP)
    config = "src/simulation/estreito/config.yaml"
    simulate(folder, config)
    print(f"==> fase 1: 15 bits, --memory {PHASE1_MEMORY}", flush=True)
    simulate(folder, config, "--memory", PHASE1_MEMORY)


def check_asic(work: Path) -> None:
    """Confira o alvo ASIC: o programa no `sim` e o `asic check`.

    Parameters
    ----------
    work : Path
        Pasta temporária dos projetos.
    """
    new(work, "asic", "--target", "asic")
    folder = work / "asic" / "hardware"
    write_program(folder)
    config = "src/asic/asic/config.yaml"
    print("==> asic", flush=True)
    for step in (("compile", "--emit", "mif"), ("sim",)):
        run(["riscv-tools", "--config", config, *step], cwd=folder)
    run(
        [
            "riscv-tools",
            "--root",
            ".",
            "asic",
            "check",
            "--platform",
            "src/asic/asic/platform.yaml",
        ],
        cwd=folder,
    )


def check_trace_pins(work: Path) -> None:
    """Gere o projeto com os pinos de `MIPI20` e de `Mictor-38`.

    Parameters
    ----------
    work : Path
        Pasta temporária dos projetos.
    """
    for name in TRACE_PLATFORMS:
        print(f"==> pinos de trace: {name}", flush=True)
        out = work / name
        run(
            ["riscv-tools", "--root", ".", "board", "generate"]
            + ["--platform", f"src/test/board/{name}/platform.yaml"]
            + ["--out", out, "--boards-dir", "boards"]
            + ["--chips-dir", "Memory/chips", "--no-boot-image"],
            cwd=ROOT,
            log=work / "pins.log",
        )
        projects = [path.read_text() for path in out.rglob("*.qsf")]
        for port in ("DBG_TCK", "DBG_TDO", "TRC_CLK", "TRC_DATA"):
            if not any(f"-to {port}" in text for text in projects):
                fail(f"{name}: o projeto não tem pino para {port}")


def start_riscv_tests(work: Path) -> subprocess.Popen[bytes]:
    """Comece os testes de depuração da RISC-V International.

    Levam muito mais que o resto, então rodam ao lado das demais
    conferências, num processador a menos que os da máquina.

    Parameters
    ----------
    work : Path
        Pasta temporária dos projetos.

    Returns
    -------
    subprocess.Popen
        O processo, com a saída em `riscv-tests.log`.
    """
    jobs = max(1, (os.cpu_count() or 2) - 1)
    with (work / "riscv-tests.log").open("wb") as log:
        return subprocess.Popen(
            [tools_python(), "-m", "testbench.debug_riscv_tests"]
            + ["--jobs", str(jobs), "--out", str(work / "riscv-tests")],
            cwd=ROOT,
            stdout=log,
            stderr=subprocess.STDOUT,
        )


def check_debug(work: Path, suite: subprocess.Popen[bytes]) -> None:
    """Confira a depuração e o trace no SoC.

    Espera os testes da RISC-V International e depois depura com o GDB e
    confere o trace de cada destino e protocolo.

    Parameters
    ----------
    work : Path
        Pasta temporária dos projetos.
    suite : subprocess.Popen
        Os testes começados por `start_riscv_tests`.

    Raises
    ------
    CheckError
        Se um teste da suíte falha.
    """
    print("==> depuração: riscv-tests/debug", flush=True)
    code = suite.wait()
    report = (work / "riscv-tests.log").read_text(errors="replace")
    print(report, end="", flush=True)
    if code != 0:
        for log in sorted((work / "riscv-tests").glob("part*/logs/*.log")):
            text = log.read_text(errors="replace")
            if re.search(r"^Result: (fail|exception)", text, re.MULTILINE):
                print(f"===== {log.name}", text[-4000:], sep="\n")
        raise CheckError(code)
    print("==> depuração e trace", flush=True)
    run(
        [
            tools_python(),
            "-m",
            "testbench.debug_flow",
            "--out",
            work / "debug",
        ],
        cwd=ROOT,
    )


def output(command: Sequence[str | Path]) -> str:
    """Rode um comando na raiz e devolva o que ele imprime.

    Parameters
    ----------
    command : sequence of str or Path
        O comando e os argumentos.

    Returns
    -------
    str
        A saída padrão do comando.

    Raises
    ------
    CheckError
        Se o comando termina com código diferente de zero.
    """
    done = subprocess.run(
        command, cwd=ROOT, check=False, capture_output=True, text=True
    )
    if done.returncode != 0:
        print(done.stderr, end="", file=sys.stderr)
        raise CheckError(done.returncode)
    return done.stdout


def fail(message: str) -> None:
    """Imprima a falha e interrompa a verificação.

    Parameters
    ----------
    message : str
        O que não conferiu.

    Raises
    ------
    CheckError
        Sempre.
    """
    print(message, file=sys.stderr)
    raise CheckError(1)


def listed_sources(config: Path) -> list[str]:
    """Leia a lista `vhdl_sources` de uma configuração.

    Parameters
    ----------
    config : Path
        O `config.yaml`.

    Returns
    -------
    list of str
        Os arquivos, na ordem em que aparecem.
    """
    found = re.search(
        r"^ +vhdl_sources: *\n((?: +- .+\n)+)",
        config.read_text(encoding="utf-8"),
        re.MULTILINE,
    )
    return [] if found is None else found.group(1).split()[1::2]


def check_test_maps(work: Path) -> None:
    """Confira o mapa e os arquivos gerados das plataformas de teste.

    Parameters
    ----------
    work : Path
        Pasta temporária dos projetos.
    """
    for platform in sorted(TEST_PLATFORMS.rglob("platform.yaml")):
        relative = platform.relative_to(ROOT)
        print(f"==> teste: mapa de {relative.parent}", flush=True)
        for step in (
            ("check-memory-map",),
            ("generate-memory-map", "--check"),
        ):
            run(
                [
                    "riscv-tools",
                    "--root",
                    ".",
                    *step,
                    "--platform",
                    relative,
                ],
                cwd=ROOT,
                log=work / "maps.log",
            )
    for name, (instr, data, icache, dcache) in VARIANTS.items():
        written = work / f"variant-{name}.vhd"
        run(
            [
                "riscv-tools",
                "--root",
                ".",
                "--memory",
                f"instr={instr},data={data},icache={icache},dcache={dcache}",
                "generate-config-pkg",
                "--platform",
                f"{MODULAR}/platform.yaml",
                "--output",
                written,
            ],
            cwd=ROOT,
            log=work / "maps.log",
        )
        kept = ROOT / MODULAR / "variants" / name / "config_pkg.vhd"
        if written.read_bytes() != kept.read_bytes():
            fail(f"desatualizado: {kept.relative_to(ROOT)}")


def check_test_sources() -> None:
    """Confira as listas de fontes das plataformas de teste."""
    print("==> teste: listas de fontes", flush=True)
    for name, targets in SOURCE_LISTS.items():
        config = TEST_PLATFORMS / name
        wanted = output(["riscv-tools", "--root", ".", "sources", *targets])
        if listed_sources(config) != wanted.split():
            fail(f"vhdl_sources de {name} difere do provides")
    for name, targets in PROJECT_LISTS.items():
        project = TEST_PLATFORMS / name
        written = re.findall(
            r"-name (?:VHDL|QIP)_FILE (\S+)",
            project.read_text(encoding="utf-8"),
        )
        wanted = [
            os.path.relpath(ROOT / source, project.parent)
            for source in output(
                ["riscv-tools", "--root", ".", "sources", *targets]
            ).split()
        ]
        if written != wanted:
            fail(f"lista de fontes de {name} difere do provides")


def tests_workspace(folder: Path) -> None:
    """Monte um repositório de testes que tem o Platform de submódulo.

    Parameters
    ----------
    folder : Path
        Pasta do repositório de testes.
    """
    shutil.copytree(ROOT, folder / "Platform", ignore=ignore_git)
    (folder / ".gitmodules").write_text(
        '[submodule "Platform"]\n\tpath = Platform\n'
        f"\turl = {ORGANIZATION}/Platform.git\n"
    )
    write_program(folder)


def check_test_layout(work: Path) -> None:
    """Compile e simule pelo `platform sync`, como o Tests faz.

    Parameters
    ----------
    work : Path
        Pasta temporária dos projetos.
    """
    folder = work / "Tests"
    tests_workspace(folder)
    for platform in SIMULATED:
        name = Path(platform).name
        print(f"==> teste: compilação e simulação de {platform}", flush=True)
        run(
            [
                "riscv-tools",
                "--root",
                ".",
                "platform",
                "sync",
                "--prefix",
                "Platform",
                "--source",
                f"Platform/src/test/{platform}/config.yaml",
                "--output",
                f"platform-{name}.yaml",
            ],
            cwd=folder,
            log=work / "layout.log",
        )
        config = folder / f"config.{name}.yaml"
        config.write_text(
            f"extends: platform-{name}.yaml\n"
            f"paths:\n  build_dir: build-{name}\n"
            "  c_dir: tests/c\n  asm_dir: tests/asm\n"
            "  include_dir: tests/include\n"
        )
        for step in (("compile", "--emit", "hex"), ("sim",)):
            run(
                ["riscv-tools", "--root", ".", "--config", config, *step],
                cwd=folder,
                log=work / "layout.log",
            )


def core_switches(package: Path) -> set[str]:
    """Leia as constantes do núcleo ligadas num `config_pkg`.

    Parameters
    ----------
    package : Path
        O `config_pkg.vhd`.

    Returns
    -------
    set of str
        Os nomes `RVE`, `ISA_*` e `PRIV_*` com valor `true` ou um número
        diferente de zero.
    """
    pattern = (
        r"^ *constant +(RVE|ISA_\w+|PRIV_\w+)\b[^:]*:[^=]*:= *"
        r"(?:true|[1-9]\d*) *;"
    )
    return set(re.findall(pattern, package.read_text(errors="replace"), re.M))


def run_category(folder: Path, work: Path, name: str, index: int) -> None:
    """Rode uma execução de uma categoria pelo caminho do consumidor.

    Parameters
    ----------
    folder : Path
        Pasta do repositório de testes.
    work : Path
        Pasta temporária dos projetos.
    name : str
        Pasta da categoria em `src/test/`.
    index : int
        Posição da execução no `runs.json`.

    Raises
    ------
    CheckError
        Se um comando falha ou o `config_pkg` compilado não tem o
        conjunto de extensões da execução.
    """
    runs = TEST_PLATFORMS / name / "runs.json"
    entry = json.loads(runs.read_text())[index]
    profile: str = entry.get("profile", "")
    options = ["--memory", entry["memory"]]
    if profile:
        options += ["--profile", profile]
    label = entry.get("name", str(index))
    print(f"==> categoria {name}: {label}", flush=True)
    wanted = core_switches(TEST_PLATFORMS / name / "config_pkg.vhd")
    checks = CATEGORY_INTERRUPTS if "PRIV_M_INTERRUPTS" in wanted else ()
    write_program(folder, (*CATEGORY_HEAD, *checks, *CATEGORY_TAIL))
    wanted |= {
        f"ISA_{extension.upper()}"
        for extension in ADDED_BY_RUN
        if extension in profile.split("_")
    }
    source = f"Platform/src/test/{name}/config.yaml"
    # O boot inclui o fragmento do Zifencei quando o boot_config.h o
    # declara, então a execução que o acrescenta regrava os gerados. As
    # demais usam os versionados: o generate-memory-map recusa
    # instruções externas sem Zifencei (V-I2).
    if "zifencei" in profile.split("_"):
        run(
            [
                "riscv-tools",
                "--root",
                "Platform",
                *options,
                "generate-memory-map",
                "--platform",
                f"src/test/{name}/platform.yaml",
            ],
            cwd=folder,
            log=work / "category.log",
        )
    run(
        [
            "riscv-tools",
            "--root",
            ".",
            *options,
            "platform",
            "sync",
            "--prefix",
            "Platform",
            "--source",
            source,
            "--output",
            "platform-category.yaml",
        ],
        cwd=folder,
        log=work / "category.log",
    )
    build = f"build-{name}-{index}"
    config = folder / "config.category.yaml"
    config.write_text(
        "extends: platform-category.yaml\n"
        f"paths:\n  build_dir: {build}\n"
        "  c_dir: tests/c\n  asm_dir: tests/asm\n"
        "  include_dir: tests/include\n"
    )
    for step in (("compile", "--emit", "hex"), ("sim",)):
        run(
            [
                "riscv-tools",
                "--root",
                ".",
                *options,
                "--config",
                config,
                *step,
            ],
            cwd=folder,
            log=work / "category.log",
        )
    compiled = list((folder / build).rglob("config_pkg.vhd"))
    if not compiled or core_switches(compiled[0]) != wanted:
        fail(f"{name}: o config_pkg de {label} não tem o conjunto declarado")


def check_categories(work: Path) -> None:
    """Confira cada execução de cada categoria de `src/test/`.

    Parameters
    ----------
    work : Path
        Pasta temporária dos projetos.
    """
    folder = work / "categorias"
    tests_workspace(folder)
    for runs in sorted(TEST_PLATFORMS.glob("*/runs.json")):
        for index in range(len(json.loads(runs.read_text()))):
            run_category(folder, work, runs.parent.name, index)
            shutil.rmtree(folder / f"build-{runs.parent.name}-{index}")


def tools_python() -> str:
    """Devolva o Python do `riscv-tools`, que traz o `pytest`.

    Returns
    -------
    str
        O interpretador que a primeira linha do `riscv-tools` indica.
    """
    executable = shutil.which("riscv-tools")
    if executable is None:
        raise CheckError(127)
    first = Path(executable).read_text().splitlines()[0]
    return first.removeprefix("#!")


def check_sdk(work: Path) -> None:
    """Confira o SDK: testes, programas em C, C++ e Rust.

    Parameters
    ----------
    work : Path
        Pasta temporária dos projetos.
    """
    new(
        work, "sdk", "--target", "simulation", "--peripherals", SDK_PERIPHERALS
    )
    print("==> sdk: testes", flush=True)
    run(
        [
            tools_python(),
            "-m",
            "pytest",
            "-q",
            "-p",
            "no:cacheprovider",
            "sdk/tests",
        ],
        cwd=ROOT,
        env={"PYTHONPATH": "sdk", "PYTHONDONTWRITEBYTECODE": "1"},
    )
    app(work, "sdk", "c", "spike", "simulate")
    app(work, "sdk", "cpp", "spike", "simulate")
    app(work, "de0-cv", "c", "build")
    if shutil.which("cargo") and shutil.which("clang"):
        app(work, "sdk", "rust", "spike", "simulate")
    else:
        print("==> sdk: rust não conferido, faltam cargo e clang")


def check_targets(work: Path) -> None:
    """Confira cada alvo, o SDK e as plataformas de teste.

    Parameters
    ----------
    work : Path
        Pasta temporária dos projetos.
    """
    check_extensions()
    check_boards(work)
    check_simulation(work)
    check_phase1(work)
    check_narrow_address(work)
    check_asic(work)
    check_sdk(work)
    check_test_maps(work)
    check_trace_pins(work)
    check_test_sources()
    check_test_layout(work)
    check_categories(work)


def main(argv: list[str] | None = None) -> int:
    """Confira os submódulos e rode a verificação de cada alvo.

    Parameters
    ----------
    argv : list of str, optional
        As partes a rodar, de `GROUPS`; sem elas, todas.

    Returns
    -------
    int
        Zero se tudo passou, ou o código do comando que falhou.
    """
    wanted = (sys.argv[1:] if argv is None else argv) or list(GROUPS)
    if set(wanted) - set(GROUPS):
        print(f"partes: {', '.join(GROUPS)}", file=sys.stderr)
        return 2
    for module in MODULES:
        if not (ROOT / module / "paths.yaml").is_file():
            print(
                f"falta o submódulo {module}: git submodule update --init",
                file=sys.stderr,
            )
            return 1
    with tempfile.TemporaryDirectory() as folder:
        work = Path(folder)
        suite = start_riscv_tests(work) if "debug" in wanted else None
        try:
            if "targets" in wanted:
                check_targets(work)
            if suite is not None:
                check_debug(work, suite)
        except CheckError as error:
            return error.code
        finally:
            if suite is not None and suite.poll() is None:
                suite.terminate()
                suite.wait()
    print("==> tudo passou")
    return 0


if __name__ == "__main__":
    sys.exit(main())
