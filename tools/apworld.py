"""Read the facts this pack takes from an nfsu2-apworld: a checkout or a
built `.apworld`, imported without Archipelago.

The world's package is registered without running its `__init__.py` (which
registers the Archipelago world), so `gamedata`, `ids` and `career.model`
import alone.
"""

from __future__ import annotations

import hashlib
import importlib
import importlib.util
import json
import subprocess
import sys
import tempfile
import zipfile
from dataclasses import dataclass, fields
from pathlib import Path
from types import ModuleType
from typing import Any

PACKAGE = "nfsu2_pack_world"

#: the apworld files the sync fingerprints: the modules it imports, every data
#: file `game_data()` reads, the neighbourhood names, the options, the tracker
#: block's writer, and the apworld's tracker page, which describes this pack
DEPENDS = (
    "archipelago.json",
    "bundle.py",
    "gamedata.py",
    "ids.py",
    "options.py",
    "career/model.py",
    "career/writes.py",
    "data/ids.json",
    "data/career_events.json",
    "data/career_shops.json",
    "data/career_stages.json",
    "data/items.json",
    "data/money_pickups.json",
    "data/neighbourhoods.json",
    "data/part_unlocks.json",
    "data/perf_groups.json",
    "data/regions.json",
    "data/showcase_offers.json",
    "data/showcases.json",
    "data/sponsors.json",
    "data/visual_rating_bands.json",
    "docs/tracker_en.md",
)


@dataclass
class World:
    root: Path
    gamedata: ModuleType
    data: Any
    ids: ModuleType
    meta: dict
    fingerprint_inputs: dict[str, bytes]
    option_source: str
    career_defaults: dict
    choices: dict
    tag: str | None
    commit: str | None
    released: dict | None


def _git(root: Path, *args: str) -> str | None:
    try:
        out = subprocess.run(["git", "-C", str(root), *args], check=True,
                             capture_output=True, text=True)
    except (OSError, subprocess.CalledProcessError):
        return None
    return out.stdout.strip() or None


def _import(root: Path) -> tuple[ModuleType, ModuleType, ModuleType]:
    for name in [m for m in sys.modules if m == PACKAGE or m.startswith(PACKAGE + ".")]:
        del sys.modules[name]
    spec = importlib.util.spec_from_file_location(
        PACKAGE, root / "__init__.py", submodule_search_locations=[str(root)])
    package = importlib.util.module_from_spec(spec)
    sys.modules[PACKAGE] = package
    gamedata = importlib.import_module(PACKAGE + ".gamedata")
    ids = importlib.import_module(PACKAGE + ".ids")
    model = importlib.import_module(PACKAGE + ".career.model")
    return gamedata, ids, model


def _released(root: Path) -> dict | None:
    """The newest tagged release reachable from HEAD."""
    tag = _git(root, "describe", "--tags", "--abbrev=0", "HEAD")
    if tag is None:
        return None
    commit = _git(root, "rev-list", "-n", "1", tag)
    meta = _git(root, "show", f"{tag}:archipelago.json")
    version = json.loads(meta)["world_version"] if meta else None
    return {"tag": tag, "commit": commit, "world_version": version}


def load(path: Path, scratch: Path | None = None) -> World:
    """The world at `path`: a checkout directory or a `.apworld` zip."""
    path = path.resolve()
    if path.is_file():
        if scratch is None:
            scratch = Path(tempfile.mkdtemp(prefix="nfsu2-apworld-"))
        with zipfile.ZipFile(path) as archive:
            archive.extractall(scratch)
        packages = [p for p in scratch.iterdir() if (p / "__init__.py").exists()]
        if len(packages) != 1:
            raise SystemExit(f"! {path} holds no single world package")
        root = packages[0]
        tag = commit = None
        released = None
    else:
        root = path
        if not (root / "ids.py").exists():
            raise SystemExit(f"! {root} is not an nfsu2-apworld checkout")
        commit = _git(root, "rev-parse", "HEAD")
        tag = _git(root, "describe", "--tags", "--exact-match", "HEAD")
        dirty = _git(root, "status", "--porcelain", "--", ".", ":!build", ":!dist")
        if dirty:
            tag = None
            commit = f"{commit}+dirty" if commit else None
        released = None if tag else _released(root)
    missing = [name for name in DEPENDS if not (root / name).exists()]
    if missing:
        raise SystemExit(f"! {root} lacks files the pack is built from: {', '.join(missing)}")
    gamedata, ids, model = _import(root)
    inputs = {name: (root / name).read_bytes() for name in DEPENDS}
    meta = json.loads(inputs["archipelago.json"])
    option_source = inputs["options.py"].decode("utf-8")
    career_defaults = {f.name: f.default for f in fields(model.CareerOptions)}
    return World(root, gamedata, gamedata.game_data(), ids, meta, inputs, option_source,
                 career_defaults, model.CHOICES, tag, commit, released)


def fingerprint(world: World, data_dir: Path) -> str:
    digest = hashlib.sha256()
    for name in DEPENDS:
        digest.update(f"apworld/{name}\0".encode())
        digest.update(world.fingerprint_inputs[name])
    for path in sorted(data_dir.glob("*.json")):
        digest.update(f"data/{path.name}\0".encode())
        digest.update(path.read_bytes())
    return digest.hexdigest()[:16]
