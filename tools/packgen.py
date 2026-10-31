"""Everything the pack derives from `data/` and the apworld: the Lua id tables.

`outputs(world, data_dir)` returns {pack-relative path: file text}; the sync
command writes or compares them.
"""

from __future__ import annotations

import json
from pathlib import Path

RACE_TYPES = ("CIRCUIT", "SPRINT", "STREETX", "DRAG", "DRIFT", "SPONSOR")
SPONSOR_SLOTS = 3
DEMO_RECORDS = 1000
"""Records from here on are the demo career, not the player's."""

GENERATED_LUA = "scripts/generated/tables.lua"


class SyncError(Exception):
    """The apworld and the pack's data disagree, or the apworld breaks an
    assumption the pack's Lua is built on."""


# ---- reading -----------------------------------------------------------------

def read_data(data_dir: Path) -> dict:
    return {name: json.loads((data_dir / f"{name}.json").read_text(encoding="utf-8"))
            for name in ("races", "shops", "regions")}


# ---- checks against the apworld ---------------------------------------------

def verify(world, data: dict) -> None:
    """Refuse a sync whose apworld disagrees with `data/`."""
    problems = []
    events = world.data.career_events
    for race in data["races"]:
        index = race["index"]
        if index >= DEMO_RECORDS:
            continue
        event = events.get(index)
        if event is None:
            problems.append(f"record {index} is not in the apworld's career events")
            continue
        if event.type_name != race["type"] and race["type"] != "URL":
            problems.append(f"record {index} is a {event.type_name} in the "
                            f"apworld, a {race['type']} in data/")
        if event.name != race["name"]:
            problems.append(f"record {index} is {event.name} in the apworld, "
                            f"{race['name']} in data/")
        region = None if event.region is None else event.region.number
        if region != race.get("region"):
            problems.append(f"record {index}: map region {region} in the apworld, "
                            f"{race.get('region')} in data/")
        if region is not None and event.opens_at != race["region_opens_at"]:
            problems.append(f"record {index}: its map region opens at stage "
                            f"{event.opens_at} in the apworld, "
                            f"{race['region_opens_at']} in data/")
    if len(events) != sum(1 for r in data["races"] if r["index"] < DEMO_RECORDS):
        problems.append("data/races.json and the apworld hold different record counts")
    opens = {region.number: region.opens_at for region in world.data.map.regions}
    for region, row in data["regions"]["regions"].items():
        if opens.get(int(region)) != row["opens_at"]:
            problems.append(f"map region {region} opens at {opens.get(int(region))} in the "
                            f"apworld, {row['opens_at']} in data/")

    if problems:
        raise SyncError("\n".join(problems))


# ---- the Lua tables ----------------------------------------------------------

LUA_KEYWORDS = frozenset(
    "and break do else elseif end false for function goto if in local nil not or repeat return then true "
    "until while".split())


def lua_string(text: str) -> str:
    """`text` as a Lua string literal: UTF-8 kept raw, quotes, backslashes
    and control characters escaped."""
    out = []
    for char in text:
        if char in '"\\':
            out.append("\\" + char)
        elif char == "\n":
            out.append("\\n")
        elif ord(char) < 32 or ord(char) == 127:
            out.append(f"\\{ord(char):03d}")
        else:
            out.append(char)
    return '"' + "".join(out) + '"'


def lua(value, indent: str = "") -> str:
    """`value` as a Lua literal; a list with None holes keeps its indices."""
    if value is None:
        return "nil"
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, (int, float)):
        return repr(value)
    if isinstance(value, str):
        return lua_string(value)
    inner = indent + "  "
    if isinstance(value, dict):
        if not value:
            return "{}"
        lines = []
        for key in sorted(value, key=lambda k: (isinstance(k, str), k)):
            plain = isinstance(key, str) and key.isascii() and key.isidentifier() and key not in LUA_KEYWORDS
            left = key if plain else f"[{lua(key)}]"
            lines.append(f"{inner}{left} = {lua(value[key], inner)},")
        return "{\n" + "\n".join(lines) + "\n" + indent + "}"
    if isinstance(value, (list, tuple)):
        if any(item is None for item in value):
            return "{" + ", ".join(f"[{i + 1}] = {lua(item, inner)}"
                                   for i, item in enumerate(value) if item is not None) + "}"
        return "{" + ", ".join(lua(item, inner) for item in value) + "}"
    raise TypeError(f"cannot write {type(value).__name__} as Lua")


def stage_numbers(world) -> list[int]:
    return [stage.number for stage in world.data.career.stages]


def unlock_items(world) -> dict:
    """The race unlock items the apworld defines: per stage its race group
    items (by race type), its sponsor slot items (by slot, from 1) and its
    finale, by id."""
    ids = world.ids
    items = ids.item_name_to_id()
    out = {"group_items": {}, "slot_items": {}, "finale_items": {}, "item_names": {}}
    for stage in stage_numbers(world):
        for kind in RACE_TYPES:
            name = ids.race_group_name(stage, kind)
            if name in items:
                out["group_items"].setdefault(stage, {})[kind] = items[name]
        for slot in range(1, SPONSOR_SLOTS + 1):
            name = ids.sponsor_slot_name(stage, slot - 1)
            if name in items:
                out["slot_items"].setdefault(stage, {})[slot] = items[name]
                out["item_names"][items[name]] = name
        name = ids.league_last_name(stage)
        if name in items:
            out["finale_items"][stage] = items[name]
            out["item_names"][items[name]] = name
    return out


def tables(world, data: dict, unlocks: dict) -> dict:
    ids, game = world.ids, world.data
    items = ids.item_name_to_id()
    locations = ids.location_name_to_id()
    career_races = [r for r in data["races"] if r["index"] < DEMO_RECORDS]

    # Every race location of the datapackage, by id: the stage it is offered
    # at and its own item (the race's unlock under race_sanity: full; a
    # finale's always). Under group unlocks the item is the (stage, race type
    # of the record) group, `group_items`, resolved once slot data says which
    # record the location is.
    race_locations: dict[int, dict] = {}
    vocabulary = ids.vocabulary(False)
    for term in vocabulary:
        if term.kind not in ("race", "finale") or term.name not in locations:
            continue
        race_location: dict = {"stage": term.stage}
        if term.kind == "finale":
            race_location["finale"] = True
            race_location["item"] = items[ids.league_last_name(term.stage)]
        elif term.word == ids.HIDDEN_KIND:
            race_location["hidden"] = True
        else:
            race_location["item"] = items[term.name]
        race_locations[locations[term.name]] = race_location
    # The grand final has no item (apworld ids.grand_final_name, rules.grand_final_rule).
    name = ids.grand_final_name()
    if name in locations:
        race_locations[locations[name]] = {"stage": game.career.grand_final.stage,
                                           "grand_final": True}

    wins: dict[int, list] = {}
    for term in vocabulary:
        if term.kind == "win" and term.name in locations:
            wins[locations[term.name]] = [term.stage, term.word.value, term.n]
    sponsor_locations: dict[int, list] = {}
    for stage in stage_numbers(world):
        for slot in range(1, SPONSOR_SLOTS + 1):
            name = ids.sponsor_slot_name(stage, slot - 1)
            if name in locations:
                sponsor_locations[locations[name]] = [stage, slot]

    parts: dict[int, dict] = {}
    garage_slots = tuple(range(world.gamedata.N_GARAGE_SLOTS))
    for part in game.shop.perf.parts:
        planned: dict = {"category": part.category}
        career_name = ids.part_location_name(part)
        if career_name in locations:
            planned["location"] = locations[career_name]
        cars = {slot: locations[name] for slot in garage_slots
                if (name := ids.part_location_name(part, slot)) in locations}
        if cars:
            planned["cars"] = cars
        parts[part.id] = planned

    signable = {stage.number: min(stage.sign_wins)
                for stage in game.career.stages if stage.sign_wins}

    return {
        "world_version": world.meta["world_version"],
        "id_scheme": {"hash": ids.scheme()["hash"]},
        "race_locations": race_locations,
        "group_items": unlocks["group_items"],
        "slot_items": unlocks["slot_items"],
        "item_names": unlocks["item_names"],
        "wins": wins,
        "sponsor_locations": sponsor_locations,
        "parts": parts,
        "race_type": {r["index"]: r["type"] for r in career_races},
        "suv": {race.index: True for race in game.career_events.values() if race.is_suv},
        "region_opens_at": {r["index"]: r["region_opens_at"] for r in career_races if "region_opens_at" in r},
        "suv_stage": game.cars.suv_stage,
        "grand_final": {"record": game.career.grand_final.index, "stage": game.career.grand_final.stage},
        "sponsor_stages": list(game.career.sponsor_stages),
        "signable": signable,
        "car_slot_stage": {slot: game.career.garage_slot_stages[slot] for slot in garage_slots},
    }


def outputs(world, data_dir: Path) -> dict[str, str]:
    data = read_data(data_dir)
    verify(world, data)
    unlocks = unlock_items(world)
    lua_tables = tables(world, data, unlocks)
    head = (f"-- Generated by tools/sync_apworld.py from nfsu2-apworld "
            f"{world.meta['world_version']} and data/. Do not edit.\n")
    return {
        GENERATED_LUA: head + "return " + lua(lua_tables) + "\n",
    }
