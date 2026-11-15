"""An Archipelago core started in-process, for the fixtures writer and the
acceptance check: `NFSU2_AP_CORE` names a checkout whose worlds/ holds this
game's apworld, `NFSU2_AP_PYLIBS` its requirements (a pip --target tree).
"""

from __future__ import annotations

import contextlib
import io
import logging
import os
import sys
from pathlib import Path

GAME = "Need for Speed Underground 2"


def generate(player_files: Path, seed: int | str, out: Path):
    """The MultiWorld of one seed generated from the YAML files in
    `player_files`, with no output files."""
    core = os.environ.get("NFSU2_AP_CORE")
    if not core or not (Path(core) / "Generate.py").exists():
        sys.exit("! set NFSU2_AP_CORE to an Archipelago checkout whose worlds/ holds this game's apworld")
    paths = [core]
    if os.environ.get("NFSU2_AP_PYLIBS"):
        paths.append(os.environ["NFSU2_AP_PYLIBS"])
    sys.path[:0] = [path for path in paths if path not in sys.path]
    os.chdir(core)
    logging.disable(logging.CRITICAL)
    import ModuleUpdate
    ModuleUpdate.update = lambda *a, **k: None
    import Generate
    import Main
    sys.argv = ["Generate.py", "--player_files_path", str(Path(player_files).resolve()),
                "--outputpath", str(Path(out).resolve()), "--seed", str(seed), "--skip_output"]
    with contextlib.redirect_stdout(io.StringIO()):
        args, seed_number = Generate.main()
        return Main.main(args, seed_number)
