"""Testes do SDK que não compilam nada.

Rodam na dev_tools, com o Python do riscv-tools:
`PYTHONPATH=sdk <python> -m pytest sdk/tests`.
"""

import io
import tomllib
from pathlib import Path
from types import SimpleNamespace
from typing import Any, cast

import pytest
from riscv_tools import ram_target
from riscv_tools.cli import common
from rv32_sdk import (
    build,
    driver_metadata,
    drivers,
    editor,
    libs,
    new,
    run,
    rust_support,
)
from rv32_sdk.project import SDK, App, validate

# A primeira memória dos testes termina na palavra 4.
FIRST: dict[str, dict[str, int]] = {"memory": {"instr_first_end": 16}}


def project(tmp_path: Path) -> Path:
    """Cria uma pasta de projeto vazia.

    Parameters
    ----------
    tmp_path : Path
        Pasta temporária do teste.

    Returns
    -------
    Path
        A pasta, agora com o ``project.yaml``.
    """
    (tmp_path / "project.yaml").write_text("name: p\n")
    return tmp_path


def as_app(namespace: SimpleNamespace) -> App:
    """Entrega o programa falso onde o SDK espera um ``App``.

    Parameters
    ----------
    namespace : SimpleNamespace
        Programa falso com só os campos que o teste usa.

    Returns
    -------
    App
        O mesmo objeto, visto como ``App``.
    """
    return cast("App", namespace)


@pytest.mark.parametrize(
    ("instance", "expected"),
    [
        ({"name": "TIMER0", "kind": "timer"}, "TIMER"),
        ({"name": "DISPLAY", "kind": "seg_display"}, "DISPLAY"),
        ({"name": "DISPLAY"}, "DISPLAY"),
        ({"name": "LEDS", "kind": "gpio"}, "GPIO"),
        ({"name": "SWITCHES"}, "GPIO"),
        ({"name": "SERIAL", "kind": "uart"}, "UART"),
    ],
)
def test_blocks_of_new_projects_find_their_driver(
    instance: dict[str, str], expected: str
) -> None:
    """Confere que cada bloco de um projeto novo acha o seu driver."""
    specs: list[dict[str, Any]] = [
        {"name": "TIMER", "instances": ["TIMER"]},
        {"name": "DISPLAY", "instances": ["DISPLAY"]},
        {"name": "GPIO", "kinds": ["gpio"], "instances": ["SWITCHES"]},
        {"name": "UART", "kinds": ["uart"], "instances": ["UART"]},
    ]
    found = [
        spec["name"]
        for spec in specs
        if driver_metadata.matches(spec, instance)
    ]
    assert found == [expected]


def test_gpio_group_indexes_follow_the_flattened_order() -> None:
    """Confere que os índices de GPIO seguem a ordem achatada."""
    groups = [("LEDS", 0, 1), ("LEDS", 1, 1), ("GPIO", 0, 8)]
    assert drivers.group_indexes(groups) == {"LEDS": 0, "GPIO": 2}


def test_cpu_requirement_uses_the_package_name(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    """Confere que o driver exige a chave pelo nome do `config_pkg`."""
    monkeypatch.setattr(
        drivers, "resolve", lambda *_: ({}, {"priv_m_interrupts": True})
    )
    app = as_app(SimpleNamespace(platform={}, platform_file=Path("p.yaml")))
    flags = drivers.cpu_flags(app)
    assert flags == {"PRIV_M_INTERRUPTS": True}
    spec = {"requires_cpu_flags": ["PRIV_M_INTERRUPTS"]}
    assert drivers.cpu_allows(spec, flags)
    assert not drivers.cpu_allows(spec, {"PRIV_M_INTERRUPTS": False})


def test_driver_paths_cannot_escape() -> None:
    """Confere que um caminho de driver não sai da pasta do projeto."""
    for value in ("../x.c", "/etc/passwd", ""):
        with pytest.raises(SystemExit):
            drivers.relative_file(value)


def test_edited_generated_files_are_preserved(tmp_path: Path) -> None:
    """Confere que um arquivo gerado e editado não é sobrescrito."""
    metadata: dict[str, Any] = {"schema": 1, "umbrella": []}
    drivers.install(tmp_path, {"A/a.h": b"one"}, metadata)
    (tmp_path / "vendor/A/a.h").write_bytes(b"mine")
    with pytest.raises(SystemExit, match="edited"):
        drivers.install(tmp_path, {"A/a.h": b"two"}, metadata)
    assert (tmp_path / "vendor/A/a.h").read_bytes() == b"mine"


@pytest.mark.parametrize("language", ["c", "cpp", "rust"])
def test_new_program_in_a_project_folder(
    tmp_path: Path, language: str
) -> None:
    """Confere que um programa novo nasce dentro da pasta do projeto."""
    folder = project(tmp_path)
    (folder / "README.md").write_text("projeto")
    new.create(language, folder)
    assert (folder / "README.md").read_text() == "projeto"
    assert (folder / "SOFTWARE.md").is_file()
    options = tomllib.loads((folder / "rv32.toml").read_text())["project"]
    assert options["language"] == language
    compose = (folder / ".devcontainer/compose.yaml").read_text()
    assert "@" not in compose.replace("@FOLDER@", "")
    assert '"/workspaces/project"' in compose
    with pytest.raises(SystemExit):
        new.create(language, folder)


def test_new_program_never_overwrites(tmp_path: Path) -> None:
    """Confere que um programa novo não sobrescreve um arquivo."""
    folder = project(tmp_path) / "app"
    (folder / "src").mkdir(parents=True)
    (folder / "src/main.c").write_text("meu")
    with pytest.raises(SystemExit, match="src/main.c"):
        new.create("c", folder)
    assert (folder / "src/main.c").read_text() == "meu"
    assert not (folder / "rv32.toml").exists()


def test_new_program_needs_a_project(tmp_path: Path) -> None:
    """Confere que um programa novo exige uma pasta de projeto."""
    with pytest.raises(SystemExit, match="projeto"):
        new.create("c", tmp_path / "solto")


@pytest.mark.parametrize(
    ("language", "example"),
    [
        (language, folder.name)
        for language in ("c", "cpp", "rust")
        for folder in sorted((SDK / language / "examples").glob("*"))
    ],
)
def test_every_example_creates(
    tmp_path: Path, language: str, example: str
) -> None:
    """Confere que cada exemplo do SDK vira um programa novo."""
    folder = project(tmp_path) / example
    written = new.create(language, folder, example)
    assert "rv32.toml" in written


def test_managed_cargo_dependencies_keep_the_users_ones(
    tmp_path: Path,
) -> None:
    """Confere que as dependências do Cargo mantêm as do usuário."""
    app = as_app(SimpleNamespace(root=tmp_path, options={}))
    manifest = tmp_path / "Cargo.toml"
    manifest.write_text('[dependencies]\nmine = "1"\n')
    rust_support.install_dependencies(app, {"a": "vendor/a"})
    assert 'a = { path = "vendor/a" }' in manifest.read_text()
    rust_support.install_dependencies(app, {})
    assert manifest.read_text() == '[dependencies]\nmine = "1"\n'


def test_editor_settings_accept_comments(tmp_path: Path) -> None:
    """Confere que as configurações do editor aceitam comentários."""
    path = tmp_path / "settings.json"
    path.write_text('{\n // a\n "url": "http://x",\n}\n')
    assert editor.read_settings(path) == {"url": "http://x"}


def test_stdio_follows_the_stdout_size(tmp_path: Path) -> None:
    """Confere que o stdio acompanha o tamanho do buffer de stdout."""
    source = tmp_path / "runtime/stdio.c"
    source.parent.mkdir()
    source.write_text(build.STDOUT_LINE + "\n")
    namespace = SimpleNamespace(
        stdout_capacity=2048, hardware=tmp_path, work=tmp_path / "work"
    )
    app = as_app(namespace)
    result = build.runtime_sources(app, ["runtime/stdio.c"])
    assert "2048u" in Path(result[0]).read_text()
    namespace.stdout_capacity = 1024
    assert build.runtime_sources(app, ["runtime/stdio.c"]) == [
        "runtime/stdio.c"
    ]


def board_app(tmp_path: Path, **options: Any) -> SimpleNamespace:
    """Cria um programa de placa sem o projeto em disco.

    Parameters
    ----------
    tmp_path : Path
        Pasta temporária do teste.
    **options : Any
        Opções do ``rv32.toml`` do programa.

    Returns
    -------
    SimpleNamespace
        O programa falso, com os campos que os testes usam.
    """
    return SimpleNamespace(
        root=tmp_path,
        options=options,
        board="de0-cv",
        name="app",
        hardware=tmp_path,
        work=tmp_path / "work",
        stdout_capacity=1024,
        platform={"reserved": {"stdout": {"base": 0x1100, "size": "1K+8"}}},
    )


@pytest.mark.parametrize(
    ("mode", "flags"),
    [
        ("full", []),
        ("fast", ["--skip-reconfigure"]),
        ("reprogram", ["--skip-recompile"]),
    ],
)
def test_fpga_runs_the_tools_under_the_board_lock(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
    mode: str,
    flags: list[str],
) -> None:
    """Confere que a FPGA roda o Tools sob o trava da placa."""
    commands: list[list[str]] = []

    def ignore(*_args: object) -> None:
        """Ignora a chamada."""

    def record(command: list[str], _cwd: object) -> None:
        """Guarda o comando que o SDK rodaria."""
        commands.append(command)

    monkeypatch.setattr(run.build, "build", ignore)
    monkeypatch.setattr(run.build, "publish", ignore)
    monkeypatch.setattr(run.build, "run", record)
    monkeypatch.setattr(run, "read_stdout", ignore)
    run.fpga(as_app(board_app(tmp_path)), mode, io.StringIO())
    command = commands[0]
    lock = command[3 : command.index("--")]
    assert lock == ["board", "lock", "--board", "de0-cv", "--wait"]
    assert command[command.index("run") :] == ["run", "--only", "app", *flags]


def test_stdout_is_read_from_the_reserved_region(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """Confere que o stdout é lido da região reservada da RAM."""
    namespace = board_app(tmp_path)
    namespace.work.mkdir()
    (namespace.work / "config.yaml").write_text("")
    reads: list[tuple[int, int]] = []

    def read_words(
        _link: object, _target: object, offset: int, count: int
    ) -> list[int]:
        """Devolve as palavras que a RAM teria no deslocamento dado."""
        reads.append((offset, count))
        if count == 2 and len(reads) == 1:
            return [5, 0]
        return [int.from_bytes(b"ola\n", "little"), ord("!")]

    def load_config(_path: object) -> dict[str, Any]:
        """Devolve a configuração com a base da RAM."""
        return {"memory": {"data_base": 0x1000}}

    def jtag_link(_config: object) -> str:
        """Devolve um enlace falso."""
        return "link"

    def target_from_config(*_args: object) -> str:
        """Devolve um alvo de RAM falso."""
        return "ram"

    monkeypatch.setattr(run, "load_config", load_config)
    monkeypatch.setattr(common, "jtag_link", jtag_link)
    monkeypatch.setattr(ram_target, "target_from_config", target_from_config)
    monkeypatch.setattr(ram_target, "read_words", read_words)
    raw = io.BytesIO()
    sink = io.TextIOWrapper(raw)
    run.read_stdout(as_app(namespace), sink)
    assert raw.getvalue() == b"ola\n!"
    assert reads == [(64, 2), (66, 2)]


@pytest.mark.parametrize("count", [1, 2, 3])
def test_a_platform_takes_several_memories_on_each_side(count: int) -> None:
    """Confere que a plataforma aceita várias memórias de cada lado."""
    segment = {"type": "emulated", "size": "64K"}
    validate(
        {
            "core": {"xlen": 32, "base": "I"},
            "memory": {
                "instructions": [segment] * count,
                "data": [segment] * count,
            },
            "reserved": {"stdout": {}, "tohost": {}, "fromhost": {}},
        }
    )


def test_a_platform_needs_both_memory_sides() -> None:
    """Confere que a plataforma exige memória de código e de dados."""
    with pytest.raises(SystemExit, match="memory.data"):
        validate(
            {
                "core": {"xlen": 32, "base": "I"},
                "memory": {"instructions": [{}], "data": []},
            }
        )


def compiled(
    tmp_path: Path, words: list[int], target: str = "fpga"
) -> SimpleNamespace:
    """Cria um programa de placa com um `.mif` de `words` palavras.

    Parameters
    ----------
    tmp_path : Path
        Pasta temporária do teste.
    words : list of int
        Palavras que o ``.mif`` contém.
    target : str, optional
        Alvo do programa, por padrão ``fpga``.

    Returns
    -------
    SimpleNamespace
        O programa falso, com o ``.mif`` gravado.
    """
    app = board_app(tmp_path)
    app.target = target
    mif = app.work / "build/real/app.mif"
    mif.parent.mkdir(parents=True)
    lines = [f"    {i:04X} : {w:08X};" for i, w in enumerate(words)]
    mif.write_text(
        "DATA_RADIX=HEX;\nCONTENT BEGIN\n" + "\n".join(lines) + "\nEND;\n"
    )
    return app


def test_a_program_past_the_first_memory_is_refused(tmp_path: Path) -> None:
    """Confere que um programa além da primeira memória é recusado."""
    app = compiled(tmp_path, [1, 2, 3, 4, 0, 5])
    with pytest.raises(SystemExit, match="passa 8 bytes.*0x00000010"):
        build.check_first_memory(as_app(app), FIRST)


@pytest.mark.parametrize(
    ("words", "target", "config"),
    [
        ([1, 2, 3, 4, 0, 0], "fpga", FIRST),
        ([1, 2, 3, 4, 5], "simulation", FIRST),
        ([1, 2, 3, 4, 5], "fpga", {"memory": {}}),
    ],
)
def test_a_program_the_tools_accepts_passes(
    tmp_path: Path,
    words: list[int],
    target: str,
    config: dict[str, dict[str, int]],
) -> None:
    """Confere que um programa que o Tools aceita passa."""
    app = compiled(tmp_path, words, target)
    build.check_first_memory(as_app(app), config)


def test_a_board_platform_refuses_to_simulate(tmp_path: Path) -> None:
    """Confere que uma plataforma de placa recusa a simulação."""
    app = board_app(tmp_path)
    app.target = "fpga"
    with pytest.raises(SystemExit, match="não tem simulação"):
        run.simulate(as_app(app), io.StringIO())


def answer(
    monkeypatch: pytest.MonkeyPatch, text: str, commands: list[list[str]]
) -> None:
    """Faça o `build-libs` falso responder o texto dado."""

    def fake(command: list[str], **_options: object) -> SimpleNamespace:
        """Guarda o comando e devolve a resposta."""
        commands.append(command)
        return SimpleNamespace(stdout=text, returncode=0)

    monkeypatch.setattr(libs.subprocess, "run", fake)


def libs_app(tmp_path: Path, language: str) -> App:
    """Cria um programa falso com a plataforma em `tmp_path`."""
    return as_app(
        SimpleNamespace(
            hardware=tmp_path,
            platform_file=tmp_path / "platform.yaml",
            language=language,
        )
    )


def test_build_libs_returns_the_data_of_the_document(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """Confere o comando e o `data` que o SDK lê do `build-libs`."""
    commands: list[list[str]] = []
    answer(monkeypatch, '{"ok": true, "data": {"target": "t"}}', commands)
    app = libs_app(tmp_path, "rust")
    assert libs.query(app, "--rust") == {"target": "t"}
    assert commands[0][3:] == [
        "build-libs",
        "--platform",
        str(tmp_path / "platform.yaml"),
        "--json",
        "--rust",
    ]


@pytest.mark.parametrize(
    ("text", "message"),
    [
        ('{"ok": false, "error": {"message": "sem rede"}}', "sem rede"),
        ("usage: riscv-tools", "não respondeu"),
    ],
)
def test_a_failed_build_libs_stops_the_program(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
    text: str,
    message: str,
) -> None:
    """Confere que a falha do `build-libs` para com a causa."""
    answer(monkeypatch, text, [])
    with pytest.raises(SystemExit, match=message):
        libs.query(libs_app(tmp_path, "rust"))


@pytest.mark.parametrize(
    ("language", "available", "expected"),
    [
        ("cpp", True, ["-isystem/c/include"]),
        ("cpp", False, []),
        ("c", True, []),
    ],
)
def test_clangd_reads_the_generated_headers_only_in_cpp(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
    language: str,
    available: bool,
    expected: list[str],
) -> None:
    """Confere quando o editor recebe os cabeçalhos gerados."""
    monkeypatch.setattr(libs, "available", lambda: available)
    answer(
        monkeypatch,
        '{"ok": true, "data": {"compile_flags": ["-isystem/c/include"]}}',
        [],
    )
    app = libs_app(tmp_path, language)
    assert editor.library_flags(app) == expected


@pytest.mark.parametrize("generated", [True, False])
def test_cargo_uses_the_generated_core_only_with_libs_build(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, generated: bool
) -> None:
    """Confere o alvo e as opções do `rustc` com e sem `libs-build`."""
    data = {
        "target": "riscv32i-unknown-none-elf",
        "rustflags": ["--sysroot=/a b", "-Ctarget-feature=+m"],
        "cargo_flags": ["-Zflag"],
        "env": {"RUSTC_BOOTSTRAP": "1"},
    }
    seen: list[tuple[list[str], dict[str, str]]] = []

    def cargo(_app: App, command: list[str], env: dict[str, str]) -> Path:
        """Guarda o comando e o ambiente do Cargo."""
        seen.append((command, env))
        return tmp_path / "libapp.a"

    def which(name: str) -> str:
        """Diz que todo comando existe."""
        return name

    def query(_app: App, *_options: str) -> dict[str, Any]:
        """Devolve o documento falso."""
        return data

    monkeypatch.delenv("CARGO_ENCODED_RUSTFLAGS", raising=False)
    monkeypatch.delenv("RUSTFLAGS", raising=False)
    monkeypatch.setattr(build.shutil, "which", which)
    monkeypatch.setattr(libs, "available", lambda: generated)
    monkeypatch.setattr(libs, "query", query)
    monkeypatch.setattr(build, "_run_cargo", cargo)
    (tmp_path / "Cargo.toml").write_text("")
    app = as_app(
        SimpleNamespace(
            root=tmp_path, options={}, rust_target="riscv32im-unknown-none-elf"
        )
    )
    drivers_made = {"hardware": {}, "drivers": []}
    monkeypatch.setattr(drivers, "driver_names", lambda _hardware: [])
    build.cargo_library(app, drivers_made, False)
    command, env = seen[0]
    target = command[command.index("--target") + 1]
    if not generated:
        assert target == "riscv32im-unknown-none-elf"
        assert "CARGO_ENCODED_RUSTFLAGS" not in env
        assert "-Zflag" not in command
        return
    assert target == data["target"]
    assert command[-1] == "-Zflag"
    flags = env["CARGO_ENCODED_RUSTFLAGS"].split("\x1f")
    assert flags[:2] == data["rustflags"]
    assert "--check-cfg=cfg(rv32_spike)" in flags
    assert env["RUSTC_BOOTSTRAP"] == "1"


@pytest.mark.parametrize(
    ("generator", "module", "expected"),
    [
        ("libs-build", "json", True),
        ("libs-build", "riscv_tools.ausente", False),
        (None, "json", False),
    ],
)
def test_libraries_need_the_generator_and_a_tools_that_uses_it(
    monkeypatch: pytest.MonkeyPatch,
    generator: str | None,
    module: str,
    expected: bool,
) -> None:
    """Confere o que a imagem precisa ter para gerar bibliotecas."""

    def which(_name: str) -> str | None:
        """Diz onde está o gerador falso."""
        return generator

    monkeypatch.setattr(libs.shutil, "which", which)
    monkeypatch.setattr(libs, "TOOLS_MODULE", module)
    assert libs.available() is expected
