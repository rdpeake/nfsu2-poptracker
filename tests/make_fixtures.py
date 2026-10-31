#!/usr/bin/env python3
"""Write the logic fixtures the Lua tests replay: real seeds and Archipelago's
own answer to "which locations are in logic with these items".

    NFSU2_AP_CORE=<Archipelago checkout with worlds/nfsu2> \\
    NFSU2_AP_PYLIBS=<its requirements, a pip --target tree> \\
        python3 tests/make_fixtures.py [--out DIR]

Per case it generates one solo seed in-process (no output files), takes the
world's slot data, and walks the seed: at each point it records every item
received (progression or not) and every location `can_reach` says is in logic, then
collects the items at part of the reachable locations and moves on. The
fixture is a Lua file (`tests/fixtures/<case>.lua`) so the tests need no JSON
reader.
"""

from __future__ import annotations

import argparse
import json
import random
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
PACK = HERE.parent
sys.path[:0] = [str(HERE), str(PACK / "tools")]

import ap_core  # noqa: E402
import packgen  # noqa: E402

CASES: dict[str, dict] = {
    "default": {"seed": 7, "options": {}},
    "full_missable": {"seed": 11, "options": {
        "race_sanity": "full",
        "stage_exit_checks": "missable",
        "suv_races": "vanilla",
        "url_races": "shuffled",
    }},
    "hidden_vanilla": {"seed": 7, "options": {
        "hidden_races": "vanilla",
    }},
    "shuffles": {"seed": 23, "options": {
        "perf_part_shuffle": "on",
        "car_shuffle": "on",
        "hidden_races": "unhidden",
        "stage_requirement": "match_seed",
        "starting_races": 8,
    }},
    "career_each": {"seed": 41, "options": {
        "perf_progressive": "false",
        "drag_part_requirement": 60,
    }},
    "per_car_progressive": {"seed": 43, "options": {
        "perf_sanity": "per_car",
    }},
    "per_car": {"seed": 31, "options": {
        "perf_sanity": "per_car",
        "perf_progressive": "false",
        "sponsor_races": "all_plain",
        "stage_advance_races": 70,
    }},
}

POINTS = 16
"""Logic snapshots per case, the start included."""
HOLD_BACK = 0.3
"""The share of reachable locations left uncollected at each step, so the
walk passes through partial states rather than whole spheres."""


def yaml_text(options: dict) -> str:
    game = ap_core.GAME
    lines = ["name: Racer", f"game: {game}",
             f"{game}:" if options else f"{game}: {{}}"]
    for key, value in options.items():
        lines.append(f"  {key}: {value}")
    return "\n".join(lines) + "\n"


def generate(case: dict, work: Path):
    """The generated MultiWorld of one solo seed."""
    player_files = work / "players"
    player_files.mkdir(parents=True, exist_ok=True)
    (player_files / "p.yaml").write_text(yaml_text(case["options"]), encoding="utf-8")
    return ap_core.generate(player_files, case["seed"], work / "out")


def slot_data_of(world) -> dict:
    data = dict(world.fill_slot_data())
    if "tracker" not in data:
        sys.exit("! the apworld's slot data has no `tracker` block; this pack "
                 "needs an apworld that ships one")
    return data


def walk(mw, player: int, rng: random.Random) -> list[dict]:
    """Logic snapshots along one play-through of the seed: in logic, and out of
    logic with the world's Universal Tracker glitches item held."""
    from BaseClasses import CollectionState
    locations = [loc for loc in mw.get_locations(player)]
    events = [loc for loc in locations if loc.address is None]
    checks = [loc for loc in locations if loc.address is not None]
    state = CollectionState(mw)
    held: dict[int, int] = {}
    for item in mw.precollected_items[player]:
        if item.code is not None:
            held[item.code] = held.get(item.code, 0) + 1
    waived = mw.worlds[player].create_item(mw.worlds[player].glitches_item_name)
    taken: set[int] = set()
    points = []
    for step in range(POINTS):
        state.sweep_for_advancements(locations=events)
        reachable = [loc for loc in checks if loc.can_reach(state)]
        glitched = state.copy()
        glitched.collect(waived, True)
        glitched.sweep_for_advancements(locations=events)
        points.append({
            "items": dict(sorted(held.items())),
            "in_logic": sorted(loc.address for loc in reachable),
            "out_of_logic": sorted(loc.address for loc in checks
                                   if loc.can_reach(glitched) and not loc.can_reach(state)),
        })
        fresh = [loc for loc in reachable if loc.address not in taken]
        if not fresh:
            break
        rng.shuffle(fresh)
        keep = int(len(fresh) * HOLD_BACK)
        batch = fresh[:max(1, len(fresh) - keep)]
        for loc in batch:
            taken.add(loc.address)
            item = loc.item
            if item is None or item.player != player:
                continue
            state.collect(item, True, loc)
            if item.code is not None:
                held[item.code] = held.get(item.code, 0) + 1
    return points


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--out", default=str(HERE / "fixtures"),
                        help="where the fixture files go")
    parser.add_argument("cases", nargs="*", help="cases to write (all by default)")
    args = parser.parse_args()
    out = Path(args.out).resolve()
    names = args.cases or list(CASES)
    for name in names:
        if name not in CASES:
            parser.error(f"no case {name!r}; cases: {', '.join(CASES)}")
    out.mkdir(parents=True, exist_ok=True)
    races = json.loads((PACK / "data" / "races.json").read_text(encoding="utf-8"))
    retail = {r["index"]: r["stage"] for r in races if r["index"] < packgen.DEMO_RECORDS}
    with tempfile.TemporaryDirectory() as tmp:
        for name in names:
            case = CASES[name]
            mw = generate(case, Path(tmp) / name)
            world = mw.worlds[1]
            fixture = {
                "case": name,
                "seed": case["seed"],
                "slot_data": slot_data_of(world),
                "locations": sorted(loc.address for loc in mw.get_locations(1)
                                    if loc.address is not None),
                "points": walk(mw, 1, random.Random(case["seed"])),
                "retail_stage": retail,
            }
            path = out / f"{name}.lua"
            path.write_text("return " + packgen.lua(fixture) + "\n", encoding="utf-8")
            print(f"{path.name}: {len(fixture['locations'])} locations, "
                  f"{len(fixture['points'])} points")
    present = sorted(p.stem for p in out.glob("*.lua") if p.stem != "index")
    (out / "index.lua").write_text("return " + packgen.lua(present) + "\n", encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
