"""Peça ao `riscv-tools build-libs` as bibliotecas geradas do núcleo.

Só vale numa imagem que tem o `libs-build` e o riscv-tools 2.5.0 ou
mais novo, o primeiro que as usa no `compile`. Sem os dois, o SDK usa
as bibliotecas que a toolchain e o `rustup` já trazem.
"""

import importlib.util
import json
import shutil
import subprocess
from typing import Any

from rv32_sdk.project import App

# O gerador de bibliotecas C e C++ que a imagem instala.
GENERATOR = "libs-build"
# O módulo que o riscv-tools ganhou junto com o uso automático do cache.
TOOLS_MODULE = "riscv_tools.libs_build.rust"


def available() -> bool:
    """Diga se a imagem gera e usa as bibliotecas sob demanda.

    Returns
    -------
    bool
        Se o `libs-build` está no `PATH` e o riscv-tools o usa.
    """
    if shutil.which(GENERATOR) is None:
        return False
    try:
        return importlib.util.find_spec(TOOLS_MODULE) is not None
    except ModuleNotFoundError:
        return False


def query(app: App, *options: str) -> dict[str, Any]:
    """Gere, ou ache no cache, as bibliotecas da plataforma do programa.

    O cache é o `build/libs` do `hardware/`, o mesmo que o `compile`
    usa. O progresso da geração vai para o terminal.

    Parameters
    ----------
    app : App
        O programa.
    *options : str
        Opções a mais do `build-libs`, como `--rust`.

    Returns
    -------
    dict of {str: Any}
        O campo `data` do documento JSON do comando.

    Raises
    ------
    SystemExit
        Se o comando falha ou não responde o documento.
    """
    command = [
        "riscv-tools",
        "--root",
        str(app.hardware),
        "build-libs",
        "--platform",
        str(app.platform_file),
        "--json",
        *options,
    ]
    print("+", " ".join(command), flush=True)
    done = subprocess.run(
        command,
        cwd=app.hardware,
        stdout=subprocess.PIPE,
        text=True,
        check=False,
    )
    try:
        document: dict[str, Any] = json.loads(done.stdout)
    except json.JSONDecodeError as error:
        print(done.stdout, end="")
        raise SystemExit(
            f"O build-libs não respondeu (código {done.returncode})."
        ) from error
    if not document.get("ok"):
        message = document.get("error", {}).get("message", "sem detalhes")
        raise SystemExit(f"build-libs: {message}")
    return document["data"]
