#!/usr/bin/env python3
"""Compare what the running pack showed with Universal Tracker and with the
apworld's own logic, for points of a played seed.

    NFSU2_AP_CORE=<Archipelago checkout with this game's world> \\
    NFSU2_AP_PYLIBS=<its requirements> \\
        python3 tests/acceptance.py YAML_DIR SEED DIR TAG [TAG ...]

Per TAG, DIR holds three captures of one point of the room, made by hand:

  recv-TAG.json  the checks sent and the items received, by name:
                 {"checked": [...], "received": [...]}
  pack-TAG.log   PopTracker's log.txt from a test copy of the pack whose
                 scripts/init.lua ends with tests/acceptance_dump.lua
  ut-TAG.log     Universal Tracker's output (stderr too), from the core's
                 directory; it keeps running after the list, so stop it:
                 python3 -c "from worlds.tracker.TrackerClient import launch;
                 launch('--nogui', '--list', '--name', SLOT, '--connect', HOST)"

It regenerates the seed in-process, collects the received items, and checks:

  (a) every checked race's pin section is cleared, and the race checks the
      pack shows in logic and unchecked are exactly UT's listed race checks;
  (b) per stage the pack's races opened, target, sponsor slot items held and
      needed, drag parts held and needed, and cleared equal the apworld's.

Exits non-zero on any difference.
"""

from __future__ import annotations

import json
import math
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import ap_core  # noqa: E402

NORMAL = 6
RACE = re.compile(r"^Stage \d (Finale|Grand Final|(?!Race Win|URL Win).+ \d+)$")


def last_block(path: Path) -> list[str]:
    lines = [l.strip() for l in path.read_text(encoding="utf-8", errors="replace").splitlines()
             if l.startswith("ACC ")]
    ends = [i for i, l in enumerate(lines) if l.startswith("ACC end ")]
    if not ends:
        raise SystemExit(f"! {path} holds no complete ACC block")
    end = ends[-1]
    number = lines[end].split()[2]
    start = lines.index(f"ACC begin {number}")
    return lines[start + 1:end]


# One listed location: Universal Tracker logs its list at error level, each
# name followed by its details, "(S2_URL_2 in City Core, opens at 7 race wins)".
UT_LISTED = re.compile(r"^ERROR:Client:(.+?)(?: \([A-Za-z0-9_]+(?: in [A-Za-z ]+)?(?:, [^)]*)?\))?$")


def ut_names(path: Path) -> set[str]:
    lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    return {match[1] for match in map(UT_LISTED.match, lines) if match}


def main() -> int:
    if len(sys.argv) < 5:
        print(__doc__)
        return 2
    player_files, seed, folder, tags = Path(sys.argv[1]), sys.argv[2], Path(sys.argv[3]).resolve(), sys.argv[4:]
    multiworld = ap_core.generate(player_files, seed, folder / "o-tmp")
    from BaseClasses import CollectionState
    world = multiworld.worlds[1]
    package = sys.modules[type(world).__module__].__package__
    rules = sys.modules[package + ".rules"]
    counter = sys.modules[package + ".gamedata"].WinCounter
    plan = world.plan
    names = {loc.address: loc.name for loc in multiworld.get_locations(1) if loc.address is not None}
    events = [loc for loc in multiworld.get_locations(1) if loc.address is None]

    failures = 0
    for tag in tags:
        received = json.loads((folder / f"recv-{tag}.json").read_text())
        state = CollectionState(multiworld)
        for item in list(multiworld.precollected_items[1]):
            state.remove(item)
        for name in received["received"]:
            state.collect(world.create_item(name), True)
        state.sweep_for_advancements(locations=events)
        checked = set(received["checked"])

        block = last_block(folder / f"pack-{tag}.log")
        pack_green, pack_board, uncleared = set(), set(), []
        for line in block:
            parts = line.split()
            if parts[1] == "race":
                location, level, open_ = int(parts[2]), int(parts[4]), int(parts[6])
                name = names.get(location)
                if name is None:
                    continue
                if name in checked:
                    if open_ != 0:
                        uncleared.append(name)
                elif level == NORMAL:
                    pack_green.add(name)
            elif parts[1] == "board":
                name = names.get(int(parts[2]))
                if name is not None and name not in checked and int(parts[3]) == NORMAL:
                    pack_board.add(name)
        ut_all = ut_names(folder / f"ut-{tag}.log")
        ut_races = {n for n in ut_all if RACE.match(n)}
        pack_all = pack_green | pack_board
        b_ok = pack_green == ut_races and not uncleared
        print(f"{tag} (a): checked {len(checked)}, pins cleared {'all' if not uncleared else uncleared[:3]}, "
              f"race checks in logic: pack {len(pack_green)}, UT {len(ut_races)}, equal {pack_green == ut_races}"
              + ("" if pack_green == ut_races else
                 f"; only pack {sorted(pack_green - ut_races)[:4]}, only UT {sorted(ut_races - pack_green)[:4]}"))
        print(f"{tag} (a, every check): pack {len(pack_all)}, UT {len(ut_all)}, equal {pack_all == ut_all}"
              + ("" if pack_all == ut_all else
                 f"; only pack {sorted(pack_all - ut_all)[:4]}, only UT {sorted(ut_all - pack_all)[:4]}"))
        failures += not b_ok or pack_all != ut_all

        pack_stage = {}
        for line in block:
            parts = line.split()
            if parts[1] == "stage":
                pack_stage[int(parts[2])] = [int(p) for p in parts[3:9]] + [parts[9] == "true"]
        rows = []
        for stage in plan.context.data.career.win_stages:
            requirements = plan.requirements[stage]
            slots = plan.sponsor_slot_items(stage, requirements.targets[counter.SPONSOR])
            need = plan.perf.drag_parts_by_stage.get(stage, 0)
            drag = sum(state.count(n, 1) for n in plan.perf.drag_counted_items)
            _, opened = rules.open_race_counter(plan, requirements.regular_feeds, world.player)
            ap = [opened(state, math.inf),
                  requirements.targets[counter.REGULAR],
                  sum(1 for item in slots if state.has(item, 1)), len(slots),
                  min(drag, need), need, state.has(f"Stage {stage} Cleared", 1)]
            same = ap == pack_stage.get(stage)
            failures += not same
            rows.append(f"    S{stage}: apworld {ap} pack {pack_stage.get(stage)} {'=' if same else 'DIFFERS'}")
        print(f"{tag} (b): [opened, target, slots held, slots needed, drag held, drag needed, cleared]")
        print("\n".join(rows))
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
