# Need for Speed: Underground 2 - PopTracker pack for Archipelago

A [PopTracker](https://github.com/black-sliver/PopTracker) pack for the Need for Speed: Underground 2
[Archipelago](https://archipelago.gg) world.

- World: [nfsu2-apworld](https://github.com/rdpeake/nfsu2-apworld).
- Game client: [nfsu2-apclient](https://github.com/rdpeake/nfsu2-apclient).
- Pack 0.1.0: for nfsu2-apworld 0.1.0.

## Install

1. Install [PopTracker](https://github.com/black-sliver/PopTracker/releases) 0.32 or newer.
2. Linux: install `zenity` (or `kdialog`). The AP button's input boxes need it.
3. Download `nfsu2-poptracker-0.1.0.zip` from the
   [v0.1.0 release page](https://github.com/rdpeake/nfsu2-poptracker/releases/tag/v0.1.0)
   ([direct link](https://github.com/rdpeake/nfsu2-poptracker/releases/download/v0.1.0/nfsu2-poptracker-0.1.0.zip)).
4. Put the zip, unextracted, in PopTracker's `packs` folder: the one beside the PopTracker program,
   `Documents/PopTracker/packs` (Windows) or `~/PopTracker/packs` (Linux).
5. Start PopTracker.

## Load and connect

1. Click the folder icon (top left).
2. Click **Need for Speed: Underground 2 (Archipelago)**, then the variant **Map tracker (Archipelago)**.
   It is the only variant.
3. Click **AP** in the toolbar. Answer the three prompts:
   - host: the room's address and port, e.g. `archipelago.gg:38281`;
   - slot: your slot name, as in your player yaml;
   - password: the room password, or empty.
4. Connected: **AP** turns green in the toolbar and the Room row, and the Options take the room's settings.
5. Start the game with nfsu2-apclient: **NOW** and **OFR** fill in.

No tracker data in the room: the Room row's status icon shows a warning and the pins have no logic.

## Bayview tab (map)

- Pin: one per race marker; races sharing a marker share a pin, one section each.
- Green: check in logic.
- Yellow: in logic except for drag parts (a sequence break).
- Red: out of logic.
- Grey: checked. A shared pin keeps the colour of its unchecked sections.
- Sponsor race: no check of its own. Green while its "Sponsor Race k" slot item is held and a sponsor is
  signable. After you sign: the signed sponsor's races follow logic, other sponsors' races are red.
- URL league race: no check of its own. Green while drivable; grey once its stage has no "URL Win" check left.
- **Follow the Game's Offers** (option button, off by default): blue = in logic but not offered by the game;
  yellow = offered by the game but out of logic. Without the client's data, pins follow logic only.
- Hints on your own checks: the pin or board section is highlighted by hint priority.
- In logic is not on the map now: the game shows a few races per type at a time (Quota on the Stats tab).
  An available race can appear only after you win others of its type.

## Career tab

- Per stage: race-win and URL-win counts, sponsor slots.
- Performance parts, as the seed's part sanity sets them: a pin per shop category; a row per car under
  per-car part sanity; none when parts are not checks.
- Part pin colour: whether the shops sell its parts yet.
- Win pin tooltip: last win sent, next win, first win in logic, any hinted win.
- Pins follow the room: ticking a section by hand does not count as sent.

## Stats tab

The game client's fields, one per row. "-" until the client sends it.

- Stage: 0 to 5, or "finished".
- Sponsor: the signed sponsor, "none", or "-" on a stage without sponsors.
- Activity, Area, Car, Cash: as in the game.
- Stars: the current car's visual rating. SUV: yes or no.
- Offered / Unoffered: races the game offers, and received races it leaves out.
- Quota: races the game offers at once, per race type, for SUV races and for hidden races.
- Blocked: what holds the offer list back, or "no".
- Race, Phase, Leg, Lap, Place: the current race, or the last one until the next starts.
- Time: the time at the last split line, or the finish time.
- Position: world coordinates, heading and speed. The client sends it at most every 5 s, after a move or turn.

## Side panel

- **Room**: status icon; **NOW** (stage, sponsor, activity, area, car, stars, SUV, cash; badge: stage);
  **OFR** (offers, left-out races, quota, block; badge: races offered, red while blocked); **RCE** (race,
  phase, leg; badge: leg of a multi-leg race).
- **Options**: a button per seed option the pack reads, as "name: value": Race Sanity, Stage Exit Checks,
  Per-Race Checks, Hidden Races, SUV Races, Sponsor Races, Performance Part Sanity, Progressive
  Performance Parts. Apworld defaults until you connect, then the room's. Flipping one changes only the
  pack's drawing.
- **Stages**: a card per stage. Badge: races open / the stage's target. White: races short. Orange: all
  open, something else holds the clear. Green: cleared in logic. "(current)": the game's stage.
- Stage card tooltip: what the clear waits on, by name, and the stage's DVDs and covers.
  Example: "Stage 3: Needs: races open 12/20, Sponsor Race 3 (Stage 3); Races won: 7".
- Unlock items beside each card: race groups, sponsor slots, finale. "!": a clear needs it and you do not
  hold it (one to hint).
- Sponsor slot tooltip: whether its stage's clear needs it, and the races it opens per sponsor (or for
  the signed sponsor).
- **Performance parts**: the part items you hold, in your seed's form (progressive counts or single parts,
  shared or per car). A colour per category; a single part's badge is its place in the category; a part
  not held is dimmed.

Logic follows the apworld's rules, in items held, not races won.

## Licence

The pack's code and data are under the MIT licence (`LICENSE`).

`images/map.png` is not: it is the game's own `TRACKMAP4000` map texture, extracted from the retail
game, and is not covered by the licence.
