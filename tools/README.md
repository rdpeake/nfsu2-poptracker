# Maintaining the pack

Nothing under `tools/`, `tests/` or `data/` ships: `.gitattributes` marks them `export-ignore`.

| path | what it is |
|---|---|
| `data/` | the static race, shop and map-region facts (positions in `images/map.png` pixels), **generated** by the maintainer's export and committed as is. Never hand-edit. |
| `tools/sync_apworld.py` | regenerates everything the pack derives from the apworld and `data/`, records `synced.json`, runs the tests |
| `tools/packgen.py` | what the sync generates (`outputs()` lists every file): the map and career-board locations, the unlock, option and part items, the shared grids, the side panel and career tab per part configuration (one file each, swapped by `scripts/options.lua`), and `scripts/generated/tables.lua` |
| `tools/apworld.py` | imports an apworld checkout or `.apworld` without Archipelago |
| `tools/board.py`, `tools/make_images.py` | the career board's geometry per variant; draws the item icons, the stage cards and the board images (ImageMagick; run by hand, the images are committed) |
| `tools/release.py` | cuts a release (below) |
| `tests/logic_test.lua` | replays `tests/fixtures/*.lua`: the pack's logic must agree with Archipelago's own at every point |
| `tests/make_fixtures.py`, `tests/ap_core.py` | writes the fixtures from real seeds; needs an Archipelago checkout with this world (the script's docstring says how) |
| `tests/room_test.lua` | the room handlers, option buttons and rule functions against a stand-in for PopTracker's Lua API |
| `tests/acceptance_dump.lua`, `tests/acceptance.py` | live acceptance: appended to a test copy's `init.lua`, the dump prints what the running pack shows to `log.txt`; `acceptance.py` compares it with Universal Tracker's `--list` and the apworld's own numbers for the same received items |

## Syncing to the apworld

```sh
python3 tools/sync_apworld.py --lua <lua 5.4>                  # write, record synced.json, test
python3 tools/sync_apworld.py --check --lua <lua 5.4>          # compare and test, write nothing
python3 tools/sync_apworld.py --apworld <checkout|.apworld>    # preview another version
python3 tools/sync_apworld.py --check --schemas <PopTracker>/schema/packs   # also validate the JSON
```

The script's docstring says which apworld it reads and what `synced.json` records. The sync refuses an
apworld whose records, regions or race types disagree with `data/`.

The pack's logic is static, keyed by fixed ids: `scripts/generated/tables.lua` holds what each location id
and retail career record is (`packgen.tables()` names every table). At connect, slot data's `tracker`
block says which record each location is and what each stage needs; the rules are then table lookups
(`scripts/logic.lua`). The game's offer quotas per stage are not in the apworld: `packgen.OFFER_QUOTAS`
carries them from the retail stage settings.

To refresh the fixtures after the apworld's logic changes, run `tests/make_fixtures.py` (its docstring
names the environment it needs).

## Versioning

- The pack follows apworld releases. `package_version` is bumped only when the pack is synced to a
  **tagged** apworld release; work on `main` against an untagged apworld is fine, but is not released.
- Compatibility is kept for published apworld releases only.
- At connect the pack checks the room: no `tracker` in slot data, or an `id_scheme` other than the one
  the pack was built for, shows a message naming both and draws the pins without logic.

## Releasing

From a clean tree whose `synced.json` names a tagged apworld:

```sh
python3 tools/release.py 0.1.0 --message "Tracker for apworld 0.1.0" [--changelog notes.txt] --dry-run
python3 tools/release.py 0.1.0 --message "Tracker for apworld 0.1.0" [--changelog notes.txt]
python3 tools/release.py 0.1.0 --recut [--dry-run]       # an unpublished release, in place
python3 tools/release.py --check-published 0.1.0
```

Before `release.py`, set the README's version lines: "Pack X: for nfsu2-apworld Y" (`synced.json`'s
`world_version`) and the release page and zip links.

The script's docstring gives the steps, the beta rule and the re-cut. `.gitattributes` decides what ships:
a new path a player does not need gets an `export-ignore` line in the same commit. The maintainer then
pushes the commits and the tag and uploads `dist/nfsu2-poptracker-VERSION.zip` as the GitHub release
asset; the manifest's `versions_url` is the raw `versions.json` on `main`.
