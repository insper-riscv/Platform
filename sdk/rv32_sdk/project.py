"""Lê o `rv32.toml` de um programa e acha a plataforma dele."""

import hashlib
import re
import tomllib
from dataclasses import dataclass
from pathlib import Path
from typing import Any

import riscv_tools.new_project  # noqa: F401  (evita o import circular do Tools)
import yaml
from riscv_tools.memory_map.core import load_platform
from riscv_tools.memory_map.expressions import evaluate
from riscv_tools.memory_map.march import march_of
from riscv_tools.project import Manifest, find_manifest

LANGUAGES = ("c", "cpp", "rust")
SDK = Path(__file__).resolve().parents[1]
# Chaves do SDK do Insper-RISC-V: a plataforma agora vem do projeto.
REMOVED_KEYS = ("platform", "platform_file", "sdk_relative_root")


@dataclass
class App:
    """Um programa e a plataforma para a qual ele é compilado."""

    root: Path
    options: dict[str, Any]
    hardware: Path
    config: Path
    platform_file: Path
    platform: dict[str, Any]
    manifest: Manifest | None

    @property
    def language(self) -> str:
        """`c`, `cpp` ou `rust`."""
        return self.options["language"]

    @property
    def name(self) -> str:
        """Nome do programa, que nomeia as imagens."""
        return self.options.get("name", "app")

    @property
    def board(self) -> str:
        """Placa do projeto; vazio na simulação e no ASIC."""
        return self.manifest.board if self.manifest else ""

    @property
    def target(self) -> str:
        """`fpga`, `simulation` ou `asic`."""
        return str(self.platform.get("target", "fpga"))

    @property
    def work(self) -> Path:
        """Pasta de trabalho do programa dentro do `hardware/`.

        O `riscv-tools` exige que as fontes e as saídas fiquem sob a
        raiz do espaço de trabalho.
        """
        key = hashlib.sha256(str(self.root).encode()).hexdigest()[:10]
        return self.hardware / "build/sdk" / f"{self.name}-{key}"

    @property
    def march(self) -> str:
        """O `-march` do núcleo da plataforma."""
        return march_of(self.platform["core"])

    @property
    def has_m(self) -> bool:
        """Se o núcleo multiplica e divide em hardware."""
        return self.march.split("_")[0].endswith("m")

    @property
    def rust_target(self) -> str:
        """O alvo do `rustc` para o núcleo."""
        name = "riscv32im" if self.has_m else "riscv32i"
        return name + "-unknown-none-elf"

    @property
    def default_ext(self) -> str:
        """As extensões no formato do cabeçalho `RV32_EXT` do Tools."""
        head, *rest = self.march.split("_")
        letters = ["M"] if head.endswith("m") else []
        return ",".join(letters + [name.capitalize() for name in rest])

    @property
    def stdout_capacity(self) -> int:
        """Bytes de texto que o buffer de `stdout` da RAM guarda."""
        region = self.platform["reserved"]["stdout"]
        return evaluate(region["size"]) - 8

    def flag(self, key: str, default: bool) -> bool:
        """Lê uma opção booleana do `rv32.toml`."""
        value = self.options.get(key, default)
        if not isinstance(value, bool):
            raise SystemExit(f"project.{key} deve ser true ou false")
        return value

    def count(self, key: str, default: int) -> int:
        """Lê uma opção inteira positiva do `rv32.toml`."""
        value = self.options.get(key, default)
        if type(value) is not int or value <= 0:
            raise SystemExit(f"project.{key} deve ser um inteiro positivo")
        return value

    def paths(self, key: str) -> list[Path]:
        """Lê uma lista de caminhos relativos ao programa."""
        value = self.options.get(key, [])
        if not isinstance(value, list) or any(
            not isinstance(item, str) or not item.strip() for item in value
        ):
            raise SystemExit(f"project.{key} deve ser uma lista de caminhos")
        return [(self.root / item).resolve() for item in value]


def hardware_of(config: Path) -> Path:
    """Acha o espaço de trabalho que contém um `config.yaml`."""
    for folder in config.parents:
        if (folder / "Platform/paths.yaml").is_file():
            return folder
    raise SystemExit(f"{config} não está num projeto com a base Platform")


def locate(start: Path, explicit: str | None) -> tuple[Path, Manifest | None]:
    """Acha o `config.yaml` da plataforma de um programa.

    Parameters
    ----------
    start : Path
        Pasta do programa.
    explicit : str or None
        `project.config` do `rv32.toml`, relativo ao programa. Sem ele,
        vale o `project.yaml` acima da pasta.

    Returns
    -------
    tuple of (Path, Manifest or None)
        O `config.yaml` e o manifesto do projeto, se houver.
    """
    try:
        folder, manifest = find_manifest(start)
    except (FileNotFoundError, ValueError) as error:
        if explicit is None:
            raise SystemExit(
                f"{error}. O programa precisa ficar dentro de um projeto do "
                "riscv-tools, ou indicar project.config no rv32.toml."
            ) from error
        folder, manifest = None, None
    if explicit is not None:
        config = (start / explicit).resolve()
    else:
        config = manifest.repo_path(folder) / manifest.config_path()
    if not config.is_file():
        raise SystemExit(f"Falta o config.yaml da plataforma: {config}")
    return config, manifest


def validate(platform: dict[str, Any]) -> None:
    """Confere o que o runtime em C e em Rust exige da plataforma."""
    core = platform.get("core", {})
    if core.get("type") != 32 or str(core.get("base", "")).upper() != "I":
        raise SystemExit("O SDK exige um núcleo RV32I (com ou sem extensões)")
    memory = platform.get("memory", {})
    # Cada lado é uma lista de memórias, que o Tools confere e o núcleo vê
    # como uma só faixa (FLASH e RAM).
    if not all(memory.get(side) for side in ("instructions", "data")):
        raise SystemExit(
            "O SDK exige memory.instructions e memory.data no platform.yaml"
        )
    if not {"stdout", "tohost", "fromhost"} <= set(
        platform.get("reserved", {})
    ):
        raise SystemExit("O SDK exige reserved.stdout, tohost e fromhost")


def load(root: Path) -> App:
    """Lê o programa de uma pasta."""
    root = root.expanduser().resolve()
    path = root / "rv32.toml"
    if not path.is_file():
        raise SystemExit(f"Falta {path}; crie o programa com rv32-new")
    options = tomllib.loads(path.read_text(encoding="utf-8")).get("project")
    if not isinstance(options, dict):
        raise SystemExit(f"{path} precisa da tabela [project]")
    if options.get("language") not in LANGUAGES:
        raise SystemExit("project.language deve ser c, cpp ou rust")
    removed = [key for key in REMOVED_KEYS if key in options]
    if options.get("cpu_profile", "auto") != "auto":
        removed.append("cpu_profile")
    if removed:
        raise SystemExit(
            f"Chaves do SDK antigo no rv32.toml: {', '.join(removed)}. "
            "A plataforma e o núcleo vêm do platform.yaml do projeto."
        )
    name = str(options.get("name", "app"))
    if not re.fullmatch(r"[A-Za-z0-9_-]+", name):
        raise SystemExit("project.name só aceita letras, dígitos, - e _")
    config, manifest = locate(root, options.get("config"))
    hardware = hardware_of(config)
    declared = yaml.safe_load(config.read_text(encoding="utf-8")) or {}
    if "memory_map" not in declared:
        raise SystemExit(f"{config} não aponta um platform.yaml")
    platform_file = (config.parent / declared["memory_map"]).resolve()
    platform = load_platform(platform_file)
    # A forma normalizada reorganiza a memória: a conferência lê o arquivo.
    validate(yaml.safe_load(platform_file.read_text(encoding="utf-8")))
    return App(
        root, options, hardware, config, platform_file, platform, manifest
    )
