#!/usr/bin/env python3
"""Sync the pack to an nfsu2-apworld: regenerate everything the pack derives
from the apworld and `data/`, record what it was built from, and test it.

    python3 tools/sync_apworld.py [--lua LUA]                 write, record, test
    python3 tools/sync_apworld.py --check [--lua LUA]         compare, test; write nothing
    python3 tools/sync_apworld.py --apworld PATH [--lua LUA]  preview another apworld

The apworld is the sibling checkout `../nfsu2-apworld`, or the checkout
`NFSU2_APWORLD` names, unless `--apworld` names a checkout or a built `.apworld`; a preview generates into a scratch
copy of the pack, runs the tests there and reports which generated files
would change, leaving the pack and `synced.json` alone. `--schemas DIR`
validates the pack's JSON against PopTracker's `schema/packs/strict/`.
Every `tests/*_test.lua` runs with `--lua` (default: `lua5.4` or `lua` on
PATH). Any failure exits non-zero.
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

TOOLS = Path(__file__).resolve().parent
PACK = TOOLS.parent
sys.path.insert(0, str(TOOLS))

import apworld  # noqa: E402
import packgen  # noqa: E402

SYNCED = "synced.json"

#: pack JSON files (globs) -> the PopTracker schema they are checked against
SCHEMA_OF = {
    "manifest.json": "manifest.json",
    "maps.json": "maps.json",
    "items/*.json": "items.json",
    "locations/*.json": "locations.json",
    "layouts/**/*.json": "layouts.json",
}


def synced_record(world, data_dir: Path) -> dict:
    record = {
        "tag": world.tag,
        "commit": world.commit,
        "world_version": world.meta["world_version"],
        "fingerprint": apworld.fingerprint(world, data_dir),
    }
    if world.tag is None:
        record["prerelease"] = True
        if world.released:
            record["released"] = world.released
    return record


def find_lua(given: str | None) -> str:
    if given:
        return given
    for name in ("lua5.4", "lua"):
        path = shutil.which(name)
        if path:
            return path
    raise SystemExit("! no Lua interpreter: pass --lua <path to lua 5.4>")


def run_tests(lua: str, root: Path) -> list[str]:
    failures = []
    tests = sorted((PACK / "tests").glob("*_test.lua"))
    if not tests:
        failures.append("no tests/*_test.lua found")
    for test in tests:
        result = subprocess.run([lua, str(test), str(root)], cwd=root,
                                capture_output=True, text=True)
        tail = (result.stdout + result.stderr).strip().splitlines()[-1:] or [""]
        print(f"  {test.name}: {'ok' if result.returncode == 0 else 'FAIL'}  {tail[0]}")
        if result.returncode != 0:
            failures.append(f"{test.name}:\n{result.stdout}{result.stderr}")
    return failures


def validate(root: Path, schemas: Path) -> list[str]:
    try:
        import jsonschema
    except ImportError:
        return ["--schemas needs the jsonschema package"]
    store = {}
    for path in list(schemas.glob("*.json")) + list((schemas / "strict").glob("*.json")):
        doc = json.loads(path.read_text(encoding="utf-8"))
        store[doc.get("$id", path.resolve().as_uri())] = doc
        store[path.resolve().as_uri()] = doc
    problems = []
    for pattern, schema_name in SCHEMA_OF.items():
        schema_path = (schemas / "strict" / schema_name).resolve()
        schema = json.loads(schema_path.read_text(encoding="utf-8"))
        resolver = jsonschema.RefResolver(schema.get("$id", schema_path.as_uri()), schema, store=store)
        validator = jsonschema.Draft202012Validator(schema, resolver=resolver)
        paths = sorted(root.glob(pattern))
        if not paths:
            problems.append(f"{pattern}: missing")
        for path in paths:
            errors = sorted(validator.iter_errors(json.loads(path.read_text(encoding="utf-8"))),
                            key=lambda e: list(e.path))
            for error in errors[:5]:
                where = "/".join(str(p) for p in error.path)
                problems.append(f"{path.relative_to(root).as_posix()}: {where}: {error.message[:200]}")
    return problems


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Sync the pack to an nfsu2-apworld.",
        epilog=__doc__.split("\n\n", 2)[2])
    parser.add_argument("--check", action="store_true",
                        help="compare the generated files instead of writing them")
    parser.add_argument("--apworld", type=Path,
                        help="preview this checkout or .apworld instead of syncing")
    parser.add_argument("--lua", help="the Lua 5.4 interpreter for the tests")
    parser.add_argument("--schemas", type=Path,
                        help="PopTracker's schema/packs directory, to validate the JSON")
    args = parser.parse_args()

    source = args.apworld or Path(os.environ.get("NFSU2_APWORLD", PACK.parent / "nfsu2-apworld"))
    world = apworld.load(source)
    data_dir = PACK / "data"
    try:
        generated = packgen.outputs(world, data_dir)
    except packgen.SyncError as error:
        print(f"! the apworld at {world.root} disagrees with data/:\n{error}")
        return 1
    record = synced_record(world, data_dir)
    lua = find_lua(args.lua)
    failures: list[str] = []
    scratch = None
    root = PACK

    if args.apworld is not None:
        scratch = tempfile.TemporaryDirectory()
        root = Path(scratch.name) / "pack"
        shutil.copytree(PACK, root, ignore=shutil.ignore_patterns(".git"))
        print(f"preview of world_version {record['world_version']} "
              f"({world.tag or world.commit or world.root}):")
    stale = [name for name, text in generated.items()
             if not (root / name).exists() or (root / name).read_text(encoding="utf-8") != text]
    if args.check and scratch is None:
        failures += [f"{name} is stale: run tools/sync_apworld.py" for name in stale]
        recorded = PACK / SYNCED
        if not recorded.exists() or json.loads(recorded.read_text(encoding="utf-8")) != record:
            failures.append(f"{SYNCED} does not match the apworld and data/: run tools/sync_apworld.py")
    else:
        for name in stale:
            (root / name).parent.mkdir(parents=True, exist_ok=True)
            (root / name).write_text(generated[name], encoding="utf-8")
        if scratch is not None:
            for name in stale:
                print(f"  would change {name}")
            if not stale:
                print("  no generated file changes")
        else:
            (PACK / SYNCED).write_text(json.dumps(record, indent=2) + "\n", encoding="utf-8")
            print(f"synced to world_version {record['world_version']} "
                  f"({record['tag'] or record['commit']}), fingerprint {record['fingerprint']}")
    failures += run_tests(lua, root)
    if args.schemas:
        failures += validate(root, args.schemas)
    if scratch is not None:
        scratch.cleanup()

    for failure in failures:
        print(f"! {failure}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
