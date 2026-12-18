"""Compila um programa pelo `riscv-tools compile` do projeto.

O SDK escreve, em `hardware/build/sdk/<programa>`, um `config.yaml` que
estende o da plataforma e um fonte que inclui o do programa. Em Rust, o
programa vira uma biblioteca estática que o `gcc` do projeto liga.
"""

import json
import os
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Any

import yaml
from riscv_tools.mem_validator import parse_mif_words
from riscv_tools.settings import load_config

from rv32_sdk import drivers, editor, libs
from rv32_sdk.project import App

CXX_OPTIONS = ["-fno-exceptions", "-fno-rtti"]
CXX_SUFFIXES = (".cpp", ".cc")
# O tamanho do buffer de stdout escrito no runtime comum.
STDOUT_LINE = "static constexpr uint32_t STDOUT_SIZE = 1024u;"


def run(
    command: list[str], cwd: Path, env: dict[str, str] | None = None
) -> None:
    """Mostre e rode um comando, parando se ele falha.

    Parameters
    ----------
    command : list of str
        O comando e os argumentos.
    cwd : Path
        A pasta em que o comando roda.
    env : dict of {str: str}, optional
        O ambiente do comando, por padrão o do processo.
    """
    print("+", " ".join(command), flush=True)
    subprocess.run(command, cwd=cwd, env=env, check=True)


def write_if_changed(path: Path, text: str) -> None:
    """Grave um arquivo só quando o conteúdo muda.

    Parameters
    ----------
    path : Path
        O arquivo.
    text : str
        O conteúdo novo.
    """
    path.parent.mkdir(parents=True, exist_ok=True)
    if not path.exists() or path.read_text(encoding="utf-8") != text:
        path.write_text(text, encoding="utf-8")


def tool(app: App, *arguments: str) -> None:
    """Rode o `riscv-tools` com o config do programa.

    Parameters
    ----------
    app : App
        O programa.
    *arguments : str
        Os argumentos do `riscv-tools`.
    """
    run(
        [
            "riscv-tools",
            "--root",
            str(app.hardware),
            "--config",
            str(app.work / "config.yaml"),
            *arguments,
        ],
        app.hardware,
    )


def prepare_drivers(app: App) -> dict[str, Any]:
    """Gere os drivers, quando o programa os pede.

    Parameters
    ----------
    app : App
        O programa.

    Returns
    -------
    dict of {str: Any}
        O que os drivers geraram, ou listas vazias sem drivers.
    """
    if app.flag("generate_drivers", True):
        return drivers.generate(app)
    return {"include_dirs": [], "sources": [], "drivers": []}


def include_dirs(app: App, generated: dict[str, Any]) -> list[Path]:
    """Devolva as pastas de cabeçalhos do programa e dos drivers.

    Parameters
    ----------
    app : App
        O programa.
    generated : dict of {str: Any}
        O que os drivers geraram.

    Returns
    -------
    list of Path
        As pastas, na ordem de busca.

    Raises
    ------
    SystemExit
        Se uma pasta declarada não existe.
    """
    listed = app.paths("include_dirs")
    for folder in listed:
        if not folder.is_dir():
            raise SystemExit(f"Pasta de cabeçalhos inexistente: {folder}")
    if generated["include_dirs"]:
        listed.append(app.root / ".rv32/include")
        listed += [app.root / item for item in generated["include_dirs"]]
    return listed


def main_source(app: App) -> Path:
    """Devolva o fonte principal de um programa em C ou C++.

    Parameters
    ----------
    app : App
        O programa.

    Returns
    -------
    Path
        O caminho do fonte.

    Raises
    ------
    SystemExit
        Se o fonte não existe.
    """
    default = "src/main.cpp" if app.language == "cpp" else "src/main.c"
    source = (app.root / str(app.options.get("source", default))).resolve()
    if not source.is_file():
        raise SystemExit(f"Fonte inexistente: {source}")
    return source


def write_wrapper(app: App, sources: list[Path]) -> None:
    """Escreva o `src.c` ou `src.cpp` que o `riscv-tools` compila.

    Parameters
    ----------
    app : App
        O programa.
    sources : list of Path
        Os fontes que o arquivo inclui.

    Raises
    ------
    SystemExit
        Se o nome de um fonte tem aspas ou quebra de linha.
    """
    folder = app.work / "c" / app.name
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True)
    # O Tools tira o -march do cabeçalho do fonte; sem ele, vale rv32i.
    lines = ["/* Gerado pelo SDK; não edite. */"]
    if app.default_ext:
        lines.append(f"// RV32_EXT: {app.default_ext}")
    timeout = app.options.get("timeout_seconds")
    if timeout is not None:
        lines.append(f"// RV32_TIMEOUT_S: {float(timeout):g}")
    for source in sources:
        if '"' in str(source) or "\n" in str(source):
            raise SystemExit(f"Nome de arquivo não suportado: {source}")
        lines.append(f'#include "{source}"')
    if not sources:
        lines.append("typedef int rv32_application;")
    suffix = ".cpp" if app.language == "cpp" else ".c"
    (folder / f"src{suffix}").write_text("\n".join(lines) + "\n")


def runtime_sources(app: App, listed: list[str]) -> list[str]:
    """Ajuste o `stdio.c` ao tamanho do `stdout` da plataforma.

    Parameters
    ----------
    app : App
        O programa.
    listed : list of str
        Os fontes do runtime.

    Returns
    -------
    list of str
        Os mesmos fontes, com o `stdio.c` trocado pela cópia ajustada.

    Raises
    ------
    SystemExit
        Se o `stdout` não cabe ou o `stdio.c` não traz o tamanho.
    """
    capacity = app.stdout_capacity
    if capacity <= 0:
        raise SystemExit("reserved.stdout precisa de mais de 8 bytes")
    result: list[str] = []
    for item in listed:
        if Path(item).name == "stdio.c" and capacity != 1024:
            text = (app.hardware / item).read_text(encoding="utf-8")
            if STDOUT_LINE not in text:
                raise SystemExit(f"{item}: tamanho do stdout não encontrado")
            copy = app.work / "runtime/stdio.c"
            write_if_changed(
                copy, text.replace("= 1024u;", f"= {capacity}u;", 1)
            )
            item = str(copy)
        result.append(item)
    return result


def cxx_specs(app: App, specs: str) -> tuple[str, str]:
    """Gere specs com C++ e o `syscalls.c`, sem tocar a plataforma.

    Parameters
    ----------
    app : App
        O programa.
    specs : str
        `toolchain.specs` do config da plataforma.

    Returns
    -------
    tuple of (str, str)
        O specs com C++ e o `syscalls.c`, na pasta de trabalho.

    Raises
    ------
    SystemExit
        Se o `platform.yaml` não gera o specs pedido.
    """
    data = yaml.safe_load(app.platform_file.read_text(encoding="utf-8"))
    generate = data.get("generate", {})
    out = app.work / "cxx"
    entries = [generate.get("specs"), *generate.get("bank_specs", [])]
    wanted: dict[str, dict[str, Any]] = {}
    for entry in filter(None, entries):
        name = Path(entry["path"]).name
        wanted[name] = {**entry, "path": str(out / name), "cxx": True}
    chosen = wanted.get(Path(specs).name)
    if chosen is None:
        raise SystemExit(f"O platform.yaml não gera o specs {specs}")
    primary = generate["specs"]["path"]
    data["generate"] = {
        "specs": wanted.pop(Path(primary).name),
        "syscalls": {"path": str(out / "syscalls.c")},
    }
    if wanted:
        data["generate"]["bank_specs"] = list(wanted.values())
    if "profiles" in data:
        data["profiles"] = str(
            (app.platform_file.parent / data["profiles"]).resolve()
        )
    private = out / "platform.yaml"
    write_if_changed(private, yaml.safe_dump(data, sort_keys=False))
    run(
        ["riscv-tools", "generate-memory-map", "--platform", str(private)],
        app.hardware,
    )
    return str(chosen["path"]), str(out / "syscalls.c")


def section_specs(app: App, specs: str) -> str:
    """Estenda o specs para o ligador descartar o código não usado.

    O Tools compila todos os drivers juntos com o programa; com uma
    seção por função, o `--gc-sections` do ligador tira os que ele não
    chama, o que importa nas placas com bancos de programa pequenos.

    Parameters
    ----------
    app : App
        O programa.
    specs : str
        O specs da plataforma.

    Returns
    -------
    str
        O caminho do specs estendido.
    """
    flags = "-ffunction-sections -fdata-sections"
    lines = [f"%include <{(app.hardware / specs).resolve()}>", ""]
    for name in ("cc1", "cc1plus"):
        lines += [
            f"%rename {name} rv32sdk_{name}",
            "",
            f"*{name}:",
            f"%(rv32sdk_{name}) {flags}",
            "",
        ]
    lines += [
        "%rename link rv32sdk_link",
        "",
        "*link:",
        "%(rv32sdk_link) --gc-sections",
        "",
    ]
    path = app.work / "sections.specs"
    write_if_changed(path, "\n".join(lines) + "\n")
    return str(path)


def write_config(app: App, extra: list[Path]) -> dict[str, Any]:
    """Escreva o `config.yaml` do programa e devolva o config completo.

    Parameters
    ----------
    app : App
        O programa.
    extra : list of Path
        Fontes e bibliotecas ligadas junto do runtime.

    Returns
    -------
    dict of {str: Any}
        O config completo, já carregado.
    """
    work = app.work
    work.mkdir(parents=True, exist_ok=True)
    base = load_config(app.config)
    sources = runtime_sources(app, list(base["paths"]["sources"]))
    data: dict[str, Any] = {
        "extends": os.path.relpath(app.config, work),
        "paths": {
            "build_dir": str((work / "build").relative_to(app.hardware)),
            "c_dir": str((work / "c").relative_to(app.hardware)),
            "asm_dir": str((work / "asm").relative_to(app.hardware)),
        },
        "run_log": {"logs_dir": str(app.root / "logs")},
    }
    specs = base["toolchain"]["specs"]
    toolchain: dict[str, Any] = {}
    if app.language == "cpp":
        specs, syscalls = cxx_specs(app, specs)
        options = [] if app.flag("exceptions", False) else CXX_OPTIONS
        toolchain = {"cxx": True, "libc": "picolibc", "cxx_options": options}
        sources.append(syscalls)
    data["toolchain"] = {"specs": section_specs(app, specs), **toolchain}
    data["paths"]["sources"] = sources + [str(path) for path in extra]
    if app.target != "fpga":
        cycles = app.count("simulation_timeout_cycles", 2_000_000)
        data["sim"] = {
            "env": {
                "SIM_TIMEOUT_CYCLES": str(cycles),
                "RV32_SIM_STDOUT_FILE": str(work / "sim-stdout.bin"),
            }
        }
    write_if_changed(
        work / "config.yaml", yaml.safe_dump(data, sort_keys=False)
    )
    return load_config(work / "config.yaml")


def rust_flags(generated: dict[str, Any], spike: bool) -> str:
    """Monte os `cfg` que dizem ao Rust o que a plataforma tem.

    Parameters
    ----------
    generated : dict of {str: Any}
        O que os drivers geraram.
    spike : bool
        Se o programa roda no Spike.

    Returns
    -------
    str
        As opções para o `RUSTFLAGS`.
    """
    flags: list[str] = []
    for name in drivers.driver_names(generated["hardware"]):
        flags.append(f"--check-cfg=cfg(rv32_has_{name.lower()})")
    flags.append("--check-cfg=cfg(rv32_spike)")
    flags += [
        f"--cfg=rv32_has_{name.lower()}" for name in generated["drivers"]
    ]
    if spike:
        flags.append("--cfg=rv32_spike")
    return " ".join(flags)


def cargo_library(app: App, generated: dict[str, Any], spike: bool) -> Path:
    """Compile o programa em Rust numa biblioteca estática.

    Numa imagem com o `libs-build`, o alvo, o `core` e o `alloc` são os
    do `build-libs --rust` para o núcleo da plataforma. Sem ele, valem
    o alvo e as bibliotecas que o `rustup` instalou.

    Parameters
    ----------
    app : App
        O programa.
    generated : dict of {str: Any}
        O que os drivers geraram.
    spike : bool
        Se o programa roda no Spike, sem os periféricos.

    Returns
    -------
    Path
        A biblioteca estática (`.a`) que o Cargo gerou.

    Raises
    ------
    SystemExit
        Se faltam o `cargo`, o manifesto ou a biblioteca estática.
    subprocess.CalledProcessError
        Se o Cargo falha.
    """
    if shutil.which("cargo") is None:
        raise SystemExit(
            "cargo não encontrado. Use o Dev Container do programa ou "
            "instale o Rust (rustup) neste ambiente."
        )
    manifest = (
        app.root / str(app.options.get("manifest", "Cargo.toml"))
    ).resolve()
    if not manifest.is_file():
        raise SystemExit(f"Manifesto do Rust inexistente: {manifest}")
    built = libs.query(app, "--rust") if libs.available() else None
    target_dir = app.root / "build" / ("cargo-spike" if spike else "cargo")
    command = [
        "cargo",
        "build",
        "--release",
        "--manifest-path",
        str(manifest),
        "--target",
        built["target"] if built else app.rust_target,
        "--target-dir",
        str(target_dir),
        "--message-format=json-render-diagnostics",
        *(built["cargo_flags"] if built else []),
    ]
    print("+", " ".join(command), flush=True)
    env = _cargo_env(generated, spike, built)
    library = _run_cargo(app, command, env)
    if library is None:
        raise SystemExit(
            'O Cargo.toml precisa de [lib] com crate-type = ["staticlib"]'
        )
    return library


def _cargo_env(
    generated: dict[str, Any],
    spike: bool,
    built: dict[str, Any] | None = None,
) -> dict[str, str]:
    """Monte o ambiente do Cargo, com o `RUSTFLAGS` do programa.

    Parameters
    ----------
    generated : dict of {str: Any}
        O que os drivers geraram.
    spike : bool
        Se o programa roda no Spike.
    built : dict of {str: Any}, optional
        O `data` do `build-libs --rust`, se o `core` é o dele.

    Returns
    -------
    dict of {str: str}
        O ambiente do processo mais as opções do `rustc` e os grupos de
        GPIO.
    """
    env = dict(os.environ)
    if built is None:
        env["RUSTFLAGS"] = " ".join(
            filter(
                None,
                [env.get("RUSTFLAGS", ""), rust_flags(generated, spike)],
            )
        )
    else:
        # Na forma codificada, o --sysroot pode ter espaços no caminho.
        encoded = env.get("CARGO_ENCODED_RUSTFLAGS")
        given = (
            encoded.split("\x1f")
            if encoded
            else env.get("RUSTFLAGS", "").split()
        )
        flags = rust_flags(generated, spike).split()
        env["CARGO_ENCODED_RUSTFLAGS"] = "\x1f".join(
            [*given, *built["rustflags"], *flags]
        )
        env.update(built["env"])
    # O índice de grupo de cada bloco de GPIO, para option_env!().
    for name, index in generated.get("gpio_groups", {}).items():
        env[f"RV32_GPIO_GROUP_{name}"] = str(index)
    return env


def _staticlib_of(message: dict[str, Any]) -> Path | None:
    """Ache a biblioteca estática numa mensagem de artefato do Cargo.

    Parameters
    ----------
    message : dict of {str: Any}
        A mensagem JSON do Cargo.

    Returns
    -------
    Path or None
        O `.a` do artefato, ou None se a mensagem não traz uma.
    """
    if message.get("reason") != "compiler-artifact":
        return None
    if "staticlib" not in message["target"]["kind"]:
        return None
    return next(
        Path(name) for name in message["filenames"] if name.endswith(".a")
    )


def _run_cargo(
    app: App, command: list[str], env: dict[str, str]
) -> Path | None:
    """Rode o Cargo, mostre o que ele diz e ache a biblioteca estática.

    Parameters
    ----------
    app : App
        O programa.
    command : list of str
        O comando do Cargo.
    env : dict of {str: str}
        O ambiente do Cargo.

    Returns
    -------
    Path or None
        A biblioteca estática, ou None se o Cargo não gerou nenhuma.

    Raises
    ------
    subprocess.CalledProcessError
        Se o Cargo falha.
    """
    library = None
    with subprocess.Popen(
        command, cwd=app.root, env=env, stdout=subprocess.PIPE, text=True
    ) as process:
        for line in process.stdout or ():
            try:
                message = json.loads(line)
            except json.JSONDecodeError:
                print(line, end="")
                continue
            rendered = message.get("message", {}).get("rendered")
            if rendered:
                print(rendered, end="", file=sys.stderr)
            library = _staticlib_of(message) or library
    if process.returncode:
        raise subprocess.CalledProcessError(process.returncode, command)
    return library


def build(app: App, emit: str, *, spike: bool = False) -> dict[str, Any]:
    """Compile o programa em `.mif` ou `.hex`.

    Parameters
    ----------
    app : App
        O programa.
    emit : str
        `mif` (placa, Spike e ASIC) ou `hex` (simulação).
    spike : bool
        Compila o Rust sem o acesso aos periféricos, que o Spike não
        tem.

    Returns
    -------
    dict of {str: Any}
        O config usado.
    """
    generated = prepare_drivers(app)
    includes = include_dirs(app, generated)
    extra = app.paths("sources")
    if app.language == "rust":
        extra = [cargo_library(app, generated, spike), *extra]
        write_wrapper(app, [])
    else:
        sources = [main_source(app)]
        if app.language == "cpp":
            # O Tools compila as fontes extras como C: as de C++ entram
            # na mesma unidade do fonte principal.
            sources += [p for p in extra if p.suffix in CXX_SUFFIXES]
            extra = [p for p in extra if p.suffix not in CXX_SUFFIXES]
        extra += [app.root / item for item in generated["sources"]]
        write_wrapper(app, sources)
    extra = list(dict.fromkeys(path.resolve() for path in extra))
    config = write_config(app, extra)
    editor.configure(app, config, includes)
    # O gcc procura nestas pastas em todas as unidades, também nas que o
    # spike-run e a simulação recompilam depois, neste mesmo processo.
    if includes:
        os.environ["CPATH"] = os.pathsep.join(str(path) for path in includes)
    shutil.rmtree(app.work / "build" / output_kind(emit), ignore_errors=True)
    tool(app, "compile", "--emit", emit, "--only", app.name)
    publish(app, emit)
    if emit == "mif" and not spike:
        check_first_memory(app, config)
    return config


def check_first_memory(app: App, config: dict[str, Any]) -> None:
    """Recuse o programa de placa que passa da primeira memória.

    Com várias memórias de instrução, o ligador usa a faixa inteira,
    mas o `riscv-tools` só grava a primeira em execução.

    Parameters
    ----------
    app : App
        O programa, já compilado em `.mif`.
    config : dict of {str: Any}
        O config usado. `memory.instr_first_end`, o primeiro byte depois
        da primeira memória, só existe com mais de uma.

    Raises
    ------
    SystemExit
        Se alguma palavra do programa fica depois da primeira memória.
    """
    end = config.get("memory", {}).get("instr_first_end")
    if app.target != "fpga" or end is None:
        return
    words = parse_mif_words(app.work / "build/real" / f"{app.name}.mif")
    last = max((index for index, word in words.items() if word), default=-1)
    excess = (last + 1) * 4 - end
    if excess > 0:
        raise SystemExit(
            f"O programa passa {excess} bytes da primeira memória de "
            f"instruções, que termina em 0x{end:08X}. Só ela é gravada com a "
            "placa em execução, e o riscv-tools recusa o resto. Diminua o "
            "programa ou aumente memory.instructions[0].size no platform.yaml"
        )


def output_kind(emit: str) -> str:
    """Devolva a pasta em que o Tools grava cada formato.

    Parameters
    ----------
    emit : str
        `mif` ou `hex`.

    Returns
    -------
    str
        `real` para `mif` e `sim` para `hex`.
    """
    return "real" if emit == "mif" else "sim"


def publish(app: App, emit: str) -> None:
    """Publique as imagens na pasta `build/` do programa.

    Parameters
    ----------
    app : App
        O programa.
    emit : str
        `mif` ou `hex`.
    """
    source = app.work / "build" / output_kind(emit)
    target = app.root / "build" / output_kind(emit)
    target.mkdir(parents=True, exist_ok=True)
    for path in source.iterdir():
        if path.is_file():
            shutil.copy2(path, target / path.name)
    print(f"Imagens em {target}")
