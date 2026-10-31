# Need for Speed: Underground 2 - PopTracker pack for Archipelago

A [PopTracker](https://github.com/black-sliver/PopTracker) pack for the Need for Speed: Underground 2
[Archipelago](https://archipelago.gg) world ([nfsu2-apworld](https://github.com/rdpeake/nfsu2-apworld);
the game client is [nfsu2-apclient](https://github.com/rdpeake/nfsu2-apclient)). It connects to your room,
reads the seed's career from slot data and shows what you can do next.

## What it shows

- **Bayview** - the city map with a pin per career race. Races sharing a marker in the game share a pin, with a section each.
- **Options** - a button per seed option the pack reads, as "name: value" (Race Sanity, Stage Exit Checks,
  Per-Race Checks, Hidden Races, SUV Races, Sponsor Races, Performance Part Sanity, Progressive
  Performance Parts). They start at the apworld's defaults and take the room's settings when you connect;
  flipping one changes only what the pack draws.
- **Performance parts** - the part items you hold, in the form your seed uses: a count per category for
  progressive parts or one item per part, for every car or per car. Each category has its own colour; an
  individual part's badge is its place in its category, and a part you do not hold is dimmed.

## Use

1. Install PopTracker 0.32 or newer and put the pack's zip in its `packs` folder.
2. Load **Need for Speed: Underground 2 (Archipelago)**, variant *Map tracker (Archipelago)*.

## Licence

The pack's code and data are under the MIT licence (`LICENSE`).

`images/map.png` is not: it is the game's own `TRACKMAP4000` map texture, extracted from the retail
game, and is not covered by the licence.
