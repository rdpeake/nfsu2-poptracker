"""Everything the pack derives from `data/` and the apworld: the map pins, the
career board, the unlock item grid and the Lua id tables.

`outputs(world, data_dir)` returns {pack-relative path: file text}; the sync
command writes or compares them.
"""

from __future__ import annotations

import ast
import json
from pathlib import Path

import board

RACE_TYPES = ("CIRCUIT", "SPRINT", "STREETX", "DRAG", "DRIFT", "SPONSOR")
RACE_TYPE_NAMES = {"CIRCUIT": "Circuit", "SPRINT": "Sprint", "STREETX": "Street X",
                   "DRAG": "Drag", "DRIFT": "Drift", "SPONSOR": "Sponsor", "URL": "URL"}
SPONSOR_SLOTS = 3
DEMO_RECORDS = 1000
"""Records from here on are the demo career, not the player's."""

MAP = "bayview"
GENERATED_LUA = "scripts/generated/tables.lua"

BOARD_NAMES = {
    "regular_wins": "Stage {s} Race Wins",
    "url_wins": "Stage {s} URL Wins",
    "sponsor": "Stage {s} Sponsor Races",
}
PART_BOARD = "Performance parts: {category}"
PART_CAR_BOARD = "Performance parts: {category} (Car {car})"


#: The options the pack reads; each changes what the pack draws or how it
#: decides logic. A button per option, in this order.
OPTIONS = ("race_sanity", "stage_exit_checks", "per_race_checks", "hidden_races", "suv_races",
           "sponsor_races", "perf_sanity", "perf_progressive")

#: The pack's own view buttons, after the option buttons, off by default and
#: never set from slot data: code -> name.
VIEW_TOGGLES = {
    "follow_offers": "Follow the Game's Offers",
}


#: The game's offer quotas per stage, from the retail stage settings (bin
#: 0x34A18, nfsu2.h circuitQuota..sprintQuota +0x30..+0x34, suvQuota +0x37):
#: the most races of each plain race type, and of SUV races, the offer rebuild
#: (0x00527D30) puts on the map. The apworld does not carry them; the hidden
#: cap (+0x41) it does. URL races have no quota.
OFFER_QUOTAS = {
    0: {"race_type": 3, "suv": 3},
    1: {"race_type": 1, "suv": 1},
    2: {"race_type": 2, "suv": 3},
    3: {"race_type": 3, "suv": 3},
    4: {"race_type": 4, "suv": 3},
    5: {"race_type": 4, "suv": 4},
}


class SyncError(Exception):
    """The apworld and the pack's data disagree, or the apworld breaks an
    assumption the pack's Lua is built on."""


def item_code_group(stage: int, kind: str) -> str:
    return f"group_{stage}_{kind.lower()}"


def item_code_slot(stage: int, slot: int) -> str:
    """A sponsor slot item's code; `slot` counts from 1, as the item names do."""
    return f"slot_{stage}_{slot}"


def item_code_finale(stage: int) -> str:
    return f"finale_{stage}"


def item_code_progressive(category: int, slot: int | None) -> str:
    return f"parts_{category}" if slot is None else f"parts_{slot + 1}_{category}"


def item_code_part(part: int, slot: int | None) -> str:
    return f"part_{part}" if slot is None else f"part_{slot + 1}_{part}"


def title_case(key: str) -> str:
    return key.replace("_", " ").title()


def section_name(race: dict) -> str:
    word = RACE_TYPE_NAMES[race["type"]]
    hidden = "Hidden " if race["hidden"] else ""
    return f"{hidden}{word} #{race['index']}"


def markers(data: dict) -> list[list[dict]]:
    """The pinned races grouped by map position: races sharing a marker share
    one pin, a section each."""
    groups: dict[tuple[int, int], list[dict]] = {}
    for race in pinned_races(data):
        groups.setdefault((round(race["x"]), round(race["y"])), []).append(race)
    return list(groups.values())


def marker_name(races: list[dict]) -> str:
    neighbourhood = title_case(races[0]["hood"])
    if len(races) == 1:
        return f"{neighbourhood}: {section_name(races[0])}"
    return f"{neighbourhood}: {len(races)} races (#" + ", #".join(str(r["index"]) for r in races) + ")"


def pin_codes(data: dict) -> dict[int, str]:
    """record -> its pin section's code."""
    return {race["index"]: f"@{marker_name(group)}/{section_name(race)}"
            for group in markers(data) for race in group}


# ---- reading -----------------------------------------------------------------

def read_data(data_dir: Path) -> dict:
    return {name: json.loads((data_dir / f"{name}.json").read_text(encoding="utf-8"))
            for name in ("races", "shops", "regions")}


def pinned_races(data: dict) -> list[dict]:
    """The career records with a place on the map."""
    return [r for r in data["races"] if r["index"] < DEMO_RECORDS and "x" in r]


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


# ---- options -----------------------------------------------------------------

def read_options(world) -> dict[str, dict]:
    """The pack's options: a choice's keys and default key and a toggle's
    default 0/1 from the career planner, which options.py builds them from,
    and the display name from options.py's source, which imports Archipelago."""
    tree = ast.parse(world.option_source)
    classes: dict[str, ast.ClassDef] = {n.name: n for n in tree.body if isinstance(n, ast.ClassDef)}
    fields: dict[str, str] = {}
    for node in classes["NFSU2Options"].body:
        if isinstance(node, ast.AnnAssign) and isinstance(node.annotation, ast.Name):
            fields[node.target.id] = node.annotation.id
    out = {}
    for name in OPTIONS:
        display = name
        for node in classes[fields[name]].body:
            if isinstance(node, ast.Assign) and isinstance(node.targets[0], ast.Name) \
                    and node.targets[0].id == "display_name":
                display = node.value.value if isinstance(node.value, ast.Constant) else None
        default = world.career_defaults[name]
        if name in world.choices:
            out[name] = {"display": display, "keys": list(world.choices[name]), "default": default}
        elif isinstance(default, bool):
            out[name] = {"display": display, "default": int(default)}
        else:
            raise SyncError(f"option {name} is neither a choice nor a toggle, "
                            f"which the pack has no button for")
    return out


def option_items(options: dict) -> list[dict]:
    """The option and view buttons: each a line of text, "Name: value", which
    scripts/options.lua writes into its badge."""
    text_line = "images/icons/text_line.png"
    out = []
    for name, option in options.items():
        if "keys" in option:
            out.append({
                "name": option["display"],
                "type": "progressive",
                "allow_disabled": False,
                "loop": True,
                "overlay_align": "left",
                "initial_stage_idx": option["keys"].index(option["default"]),
                "stages": [{"name": f"{option['display']}: {key}", "img": text_line,
                            "codes": f"{name},{name}__{key}", "inherit_codes": False}
                           for key in option["keys"]],
            })
        else:
            out.append({"name": option["display"], "type": "toggle", "img": text_line, "overlay_align": "left",
                        "codes": name, "initial_active_state": option["default"] == 1})
    for code, display in VIEW_TOGGLES.items():
        out.append({"name": display, "type": "toggle", "img": text_line, "overlay_align": "left",
                    "codes": code, "initial_active_state": False})
    return out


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
    finale, by id; each one's code; the JSON items of those that are not Lua
    items (the sponsor slot items are, scripts/panel.lua, whose tooltips change
    with the room); and the unlock grid's rows: per stage its card, group
    items, slot items and finale."""
    ids = world.ids
    items = ids.item_name_to_id()
    out = {"group_items": {}, "slot_items": {}, "finale_items": {}, "item_names": {},
           "codes": {}, "json": [], "grid": []}
    for stage in stage_numbers(world):
        row = [f"stage{stage}"]
        for kind in RACE_TYPES:
            name = ids.race_group_name(stage, kind)
            code = ""
            if name in items:
                code = item_code_group(stage, kind)
                out["group_items"].setdefault(stage, {})[kind] = items[name]
                out["codes"][items[name]] = code
                out["json"].append({"name": name, "type": "toggle",
                                    "img": f"images/icons/{kind.lower()}.png", "codes": code})
            row.append(code)
        for slot in range(1, SPONSOR_SLOTS + 1):
            name = ids.sponsor_slot_name(stage, slot - 1)
            code = ""
            if name in items:
                code = item_code_slot(stage, slot)
                out["slot_items"].setdefault(stage, {})[slot] = items[name]
                out["item_names"][items[name]] = name
                out["codes"][items[name]] = code
            row.append(code)
        name = ids.league_last_name(stage)
        code = ""
        if name in items:
            code = item_code_finale(stage)
            out["finale_items"][stage] = items[name]
            out["item_names"][items[name]] = name
            out["codes"][items[name]] = code
            out["json"].append({"name": name, "type": "toggle",
                                "img": "images/icons/finale.png", "codes": code})
        row.append(code)
        out["grid"].append(row)
    return out


def tables(world, data: dict, unlocks: dict, board_sections: dict[int, str]) -> dict:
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
    ladders: dict[int, dict[str, list[int]]] = {}
    for term in vocabulary:
        if term.kind == "win" and term.name in locations:
            wins[locations[term.name]] = [term.stage, term.word.value, term.n]
    for location, (stage, counter, _n) in sorted(wins.items(), key=lambda pair: pair[1][2]):
        if location in board_sections:
            ladders.setdefault(stage, {}).setdefault(counter, []).append(location)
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
        "finale_items": unlocks["finale_items"],
        "item_names": unlocks["item_names"],
        "unlock_item_codes": unlocks["codes"],
        "item_codes": {
            "slot": {stage: {slot: item_code_slot(stage, slot) for slot in by_slot}
                     for stage, by_slot in unlocks["slot_items"].items()},
            "finale": {stage: item_code_finale(stage) for stage in unlocks["finale_items"]},
        },
        "race_places": {r["index"]: f"{section_name(r)} in {title_case(r['hood'])}"
                        for r in career_races if "hood" in r},
        "wins": wins,
        "ladders": ladders,
        "sponsor_locations": sponsor_locations,
        "parts": parts,
        "race_type": {r["index"]: r["type"] for r in career_races},
        "suv": {race.index: True for race in game.career_events.values() if race.is_suv},
        "hidden": {r["index"]: True for r in career_races if r["hidden"]},
        "region_opens_at": {r["index"]: r["region_opens_at"] for r in career_races if "region_opens_at" in r},
        "suv_stage": game.cars.suv_stage,
        "grand_final": {"record": game.career.grand_final.index, "stage": game.career.grand_final.stage},
        "sponsor_stages": list(game.career.sponsor_stages),
        "signable": signable,
        "car_slot_stage": {slot: game.career.garage_slot_stages[slot] for slot in garage_slots},
        "pins": pin_codes(data),
        "board_sections": board_sections,
        **career_names(world),
        "offer_quotas": offer_quotas(world),
        "view_toggles": VIEW_TOGGLES,
    }


def world_json(world, name: str) -> dict:
    return json.loads(world.fingerprint_inputs[f"data/{name}.json"])


def career_names(world) -> dict:
    """The names of the hashes the client's live career key carries: the
    neighbourhood the car is in and the active car, by unsigned hash. A
    traffic car has no display text: its key names it."""
    hoods = world_json(world, "neighbourhoods")["entries"]
    cars = world_json(world, "items")["cars"]["items"]
    return {
        "neighbourhood_names": {int(hood["hash"], 16): title_case(hood["name"]) for hood in hoods},
        "car_names": {int(car["key_hash"], 16): car["text"] or title_case(car["key"]) for car in cars},
    }


def offer_quotas(world) -> dict[int, dict]:
    """Per stage, the offer quotas and the hidden-race cap."""
    out = {}
    for stage in world_json(world, "career_stages")["stages"]:
        number = stage["stage_index"]
        quota = dict(OFFER_QUOTAS[number])
        if stage["hidden_cap"] >= 0:
            quota["hidden"] = stage["hidden_cap"]
        out[number] = quota
    return out


# ---- locations ---------------------------------------------------------------

def map_pins(data: dict) -> list[dict]:
    out = []
    for group in markers(data):
        records = "|".join(str(race["index"]) for race in group)
        first = group[0]
        out.append({
            "name": marker_name(group),
            "visibility_rules": [f"$pin|{records}"],
            "map_locations": [{"map": MAP, "x": round(first["x"]), "y": round(first["y"])}],
            "sections": [{
                "name": section_name(race),
                "access_rules": [f"^$race|{race['index']}"],
                "visibility_rules": [f"$pin|{race['index']}"],
            } for race in group],
        })
    return out


def board_pins(world) -> tuple[list[dict], dict[int, str]]:
    """The career board's pins, and per location id the code of its section."""
    ids, game = world.ids, world.data
    locations = ids.location_name_to_id()
    pins = []
    codes: dict[int, str] = {}

    def pin(board_row: str, stage: int, sections: list[tuple[str, int, str]]) -> dict:
        name = BOARD_NAMES[board_row].format(s=stage)
        for label, location_id, _rule in sections:
            codes[location_id] = f"@{name}/{label}"
        return {
            "name": name,
            "map_locations": [{"map": board.MAPS[variant], "x": board.column_x(stage),
                               "y": board.row_y(board.row_index(board_row))}
                              for variant in board.VARIANTS],
            "sections": [{"name": label,
                          "access_rules": [f"^$check|{location_id}"],
                          "visibility_rules": [f"${rule}|{location_id}"]}
                         for label, location_id, rule in sections],
        }

    for stage in game.career.win_stages:
        for counter in ids.WIN_COUNTERS:
            sections = []
            for n in range(1, world.gamedata.COUNTER_CAP[counter] + 1):
                name = ids.win_name(stage, counter, n)
                if name in locations:
                    sections.append((f"Win {n}", locations[name], "rung"))
            pins.append(pin(counter.value, stage, sections))
    for stage in game.career.sponsor_stages:
        sections = [(f"Sponsor Race {slot}", locations[ids.sponsor_slot_name(stage, slot - 1)], "at")
                    for slot in range(1, SPONSOR_SLOTS + 1)]
        pins.append(pin("sponsor", stage, sections))
    part_board, part_codes = part_pins(world)
    return pins + part_board, codes | part_codes


def parts_by_category(world) -> dict[int, list[dict]]:
    """Each category's parts in the shop's order, cheapest first: ascending
    catalogue index, the order a progressive item grants them in."""
    perf = world.data.shop.perf
    out: dict[int, list] = {c: [] for c in sorted(perf.categories)}
    for part in sorted(perf.parts, key=lambda p: p.id):
        out[part.category].append(part)
    return out


def part_pins(world) -> tuple[list[dict], dict[int, str]]:
    """The career board's part pins, a section per part check: under
    perf_sanity career one pin per shop category on the career variant, under
    per_car one per garage slot and category on the per_car variant, so a
    pin's colour is one car's category. The stage a part can be bought from is
    the seed's and shows as its colour. Also per location id the code of its
    section."""
    ids = world.ids
    locations = ids.location_name_to_id()
    garage_slots = tuple(range(world.gamedata.N_GARAGE_SLOTS))
    if len(garage_slots) != board.GARAGE_SLOTS:
        raise SyncError(f"the apworld has {len(garage_slots)} garage slots; the board draws {board.GARAGE_SLOTS}")
    display = {c.category: c.display for c in world.data.shop.perf.categories.values()}
    by_category = parts_by_category(world)
    if len(by_category) != board.CATEGORIES:
        raise SyncError(f"the apworld has {len(by_category)} part categories; "
                        f"the board draws {board.CATEGORIES}")
    codes: dict[int, str] = {}

    def pin(name: str, x: int, y: int, variant: str, members: list, car_slots: tuple) -> dict:
        sections = []
        for part in members:
            for slot in ids.part_slots(car_slots):
                location_name = ids.part_location_name(part, slot)
                if location_name in locations:
                    location_id = locations[location_name]
                    section = location_name.removeprefix("Buy ")
                    codes[location_id] = f"@{name}/{section}"
                    sections.append({"name": section,
                                     "access_rules": [f"^$check|{location_id}"],
                                     "visibility_rules": [f"$part_shown|{location_id}"]})
        return {"name": name, "map_locations": [{"map": board.MAPS[variant], "x": x, "y": y}],
                "sections": sections}

    pins = []
    for index, (category, members) in enumerate(by_category.items()):
        pins.append(pin(PART_BOARD.format(category=display[category]), board.part_x(index), board.CAREER_Y,
                        "career", members, ()))
    for slot in garage_slots:
        for index, (category, members) in enumerate(by_category.items()):
            pins.append(pin(PART_CAR_BOARD.format(category=display[category], car=slot + 1), board.part_x(index),
                            board.car_y(slot), "per_car", members, (slot,)))
    return pins, codes


# ---- items -------------------------------------------------------------------

#: An unheld part item is dimmed, not greyed: its icon's colour says its
#: category (tools/make_images.py), held or not.
PART_UNHELD_FILTER = "brightness|0.4"


def part_items(world) -> tuple[list[dict], dict[int, str], dict[str, str], dict[str, list]]:
    """The part items of every configuration, generated from the apworld's own
    spellings: per (perf_sanity, perf_progressive) one set. Returns the item
    definitions, item id -> its item's code, toggle code -> its badge (the
    part's place in its category), and the layout rows of each set."""
    ids = world.ids
    names = ids.item_name_to_id()
    garage_slots = tuple(range(world.gamedata.N_GARAGE_SLOTS))
    categories = world.data.shop.perf.categories
    by_category = parts_by_category(world)
    definitions: list[dict] = []
    codes: dict[int, str] = {}
    badges: dict[str, str] = {}
    rows: dict[str, list] = {"career_progressive": [[]], "career_each": [],
                             "per_car_progressive": [], "per_car_each": []}
    for slot in (None, *garage_slots):
        progressive_row = [] if slot is None else [f"car_{slot + 1}"]
        each_rows = []
        for category, members in by_category.items():
            name = ids.part_item_name(categories[category], slot, True)
            if name in names:
                code = item_code_progressive(category, slot)
                definitions.append({"name": name, "type": "consumable",
                             "img": f"images/icons/part{category}.png",
                             "codes": code, "max_quantity": len(members)})
                codes[names[name]] = code
                progressive_row.append(code)
            row = []
            for level, part in enumerate(members, start=1):
                name = ids.part_item_name(part, slot)
                if name in names:
                    code = item_code_part(part.id, slot)
                    definitions.append({"name": name, "type": "toggle",
                                 "img": f"images/icons/part{category}.png",
                                 "disabled_img_mods": PART_UNHELD_FILTER, "codes": code})
                    codes[names[name]] = code
                    badges[code] = str(level)
                    row.append(code)
            each_rows.append(row)
        if slot is None:
            rows["career_progressive"] = [progressive_row]
            rows["career_each"] = each_rows
        else:
            rows["per_car_progressive"].append(progressive_row)
            rows["per_car_each"].append(each_rows)
    for slot in garage_slots:
        definitions.append({"name": f"Car {slot + 1}", "type": "static",
                     "img": f"images/icons/car{slot + 1}.png", "codes": f"car_{slot + 1}"})
    return definitions, codes, badges, rows


#: The part configurations, by (perf_sanity, perf_progressive), and the board
#: variant each shows. A configuration's file defines `panel_vertical`,
#: `panel_horizontal` and `career_board`, so scripts/options.lua swaps the
#: side panel and the career tab with one AddLayouts: PopTracker keeps the
#: selected tabs over one reload, not over two before the next draw.
PART_CONFIGS = {"career_progressive": "career", "career_each": "career",
                "per_car_progressive": "per_car", "per_car_each": "per_car",
                "off": "off"}


def part_config_file(config: str) -> str:
    return f"layouts/part_config/{config}.json"


def default_part_config(options: dict) -> str:
    sanity = options["perf_sanity"]["default"]
    if sanity not in ("career", "per_car"):
        return "off"
    return sanity + ("_progressive" if options["perf_progressive"]["default"] == 1 else "_each")


#: The part items of every configuration but career progressive are small,
#: so a whole set fits under the stages at 1280x720: 20 px and 1 px apart,
#: PARTS_PER_ROW to a row as wide as the stages grid. Individual parts run in
#: category order: the icon's colour says the category, the badge the part's
#: place in it.
SMALL_PART_ITEM = {"item_size": "20,20", "item_margin": "1,1"}
PARTS_PER_ROW = 18


def packed(category_rows: list[list[str]]) -> list[list[str]]:
    """One category's items after another, PARTS_PER_ROW to a row."""
    items = [code for row in category_rows for code in row]
    return [items[start:start + PARTS_PER_ROW] for start in range(0, len(items), PARTS_PER_ROW)]


def part_pieces(rows: dict[str, list]) -> dict[str, dict]:
    """The part grids, each defined once under its own key."""
    def small_grid(item_rows):
        return {"type": "itemgrid", "h_alignment": "left", **SMALL_PART_ITEM, "rows": item_rows}
    pieces = {
        "parts_career_progressive": {"type": "itemgrid", "h_alignment": "left", "item_margin": "2,2",
                                     "item_size": "32,32", "rows": rows["career_progressive"]},
        "parts_career_each": small_grid(packed(rows["career_each"])),
        "parts_per_car_progressive": small_grid(rows["per_car_progressive"]),
        "parts_off": {"type": "text", "text": "Performance parts are not checks in this seed."},
    }
    for slot, category_rows in enumerate(rows["per_car_each"], start=1):
        pieces[f"parts_per_car_each_{slot}"] = small_grid(packed(category_rows))
    return pieces


def part_config_layout(config: str, cars: int) -> dict:
    """One configuration's side panel, in both orientations (the shared
    pieces by key, and its part items), and its career board. Only per_car
    individual parts have a tab per car."""
    if config == "per_car_each":
        parts = {"type": "tabbed",
                 "tabs": [{"title": f"Car {slot}",
                           "content": {"type": "layout", "key": f"parts_per_car_each_{slot}"}}
                          for slot in range(1, cars + 1)]}
    else:
        parts = {"type": "layout", "key": f"parts_{config}"}
    group = {"type": "group", "header": "Performance parts", "content": parts}
    return {
        "panel_vertical": {
            "type": "array", "orientation": "vertical", "margin": "4,4",
            "content": [{"type": "layout", "key": "room_group"},
                        {"type": "layout", "key": "options_group"},
                        {"type": "layout", "key": "stages_group"},
                        group],
        },
        # The top-docked panel of a tall window: room, options and stages side
        # by side, the parts underneath, so no row is wider than the stages.
        "panel_horizontal": {
            "type": "array", "orientation": "vertical", "margin": "4,4",
            "content": [{"type": "array", "orientation": "horizontal",
                         "content": [{"type": "array", "orientation": "vertical",
                                      "content": [{"type": "layout", "key": "room_group"},
                                                  {"type": "layout", "key": "options_group"}]},
                                     {"type": "layout", "key": "stages_group"}]},
                        group],
        },
        "career_board": {"type": "map", "maps": [board.MAPS[PART_CONFIGS[config]]]},
    }


def dumps(value) -> str:
    return json.dumps(value, indent=2, ensure_ascii=False) + "\n"


def outputs(world, data_dir: Path) -> dict[str, str]:
    data = read_data(data_dir)
    verify(world, data)
    unlocks = unlock_items(world)
    board_locations, board_sections = board_pins(world)
    lua_tables = tables(world, data, unlocks, board_sections)
    options = read_options(world)
    lua_tables["options"] = options
    part_definitions, part_codes, part_badges, part_rows = part_items(world)
    lua_tables["part_item_codes"] = part_codes
    lua_tables["part_badges"] = part_badges
    lua_tables["part_config_files"] = {config: part_config_file(config) for config in PART_CONFIGS}
    lua_tables["default_part_config"] = default_part_config(options)
    head = (f"-- Generated by tools/sync_apworld.py from nfsu2-apworld "
            f"{world.meta['world_version']} and data/. Do not edit.\n")
    return {
        GENERATED_LUA: head + "return " + lua(lua_tables) + "\n",
        "locations/bayview.json": dumps(map_pins(data)),
        "locations/career.json": dumps(board_locations),
        "items/unlocks.json": dumps(unlocks["json"]),
        "items/options.json": dumps(option_items(options)),
        "items/parts.json": dumps(part_definitions),
        **{part_config_file(config): dumps(part_config_layout(config, len(part_rows["per_car_each"])))
           for config in PART_CONFIGS},
        "layouts/grid.json": dumps({
            "unlock_grid": {"type": "itemgrid", "h_alignment": "left",
                            "item_margin": "2,2", "item_size": "32,32",
                            "rows": unlocks["grid"]},
            **part_pieces(part_rows),
            "options_grid": {"type": "itemgrid", "h_alignment": "left",
                             "item_margin": "1,1", "item_size": "250,16",
                             "rows": [[code] for code in list(options) + list(VIEW_TOGGLES)]},
        }),
    }
