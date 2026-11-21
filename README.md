# Need for Speed: Underground 2 - PopTracker pack for Archipelago

A [PopTracker](https://github.com/black-sliver/PopTracker) pack for the Need for Speed: Underground 2
[Archipelago](https://archipelago.gg) world ([nfsu2-apworld](https://github.com/rdpeake/nfsu2-apworld);
the game client is [nfsu2-apclient](https://github.com/rdpeake/nfsu2-apclient)). It connects to your room,
reads the seed's career from slot data and shows what you can do next.

## What it shows

- **Bayview** - the city map with a pin per career race. A pin is green when its check is in logic, yellow
  when it is out of logic only for drag parts short (a sequence break), red when it is not, grey once
  checked. Races sharing a marker in the game share a pin, with a section each.
  Sponsor races have no check of their own (their checks are the stage's "Sponsor Race k" slots); their
  pins are green when the race can be driven: its slot item held and a sponsor signable. Once the game
  reports the sponsor you signed, that sponsor's races follow logic and the other sponsors' races at the
  stage are red. URL league races have no check of their own either: a league race's pin is green while it
  can be driven, grey once no "URL Win" check of its stage is left.
- **Follow the Game's Offers** (a view button, off by default): while the game client publishes its offer
  list, a pin in logic the game does not offer is blue, and a race the game offers that is out of logic is
  yellow. Without the client's data the pins follow logic alone.
- **Career** - a board with the checks that have no place in the city: per stage the race-win and URL-win
  counts and the sponsor slots, and the performance parts as the part sanity option has them - a pin per
  shop category, a row of them per car under per-car part sanity, none when parts are not checks. A part
  pin is coloured by whether the shops sell its parts yet. A win pin lists where you are on that count: the
  last win sent, the next one, the first one in logic if the next is not, and any hinted one. Pins and
  stage cards follow the room: ticking a section by hand does not count as sent.
- **Stages** - a card per stage. Its badge is the races opened against the stage's target: white while
  races are short, orange once they are all open and something else holds the clear back, green once the
  stage is cleared in logic. The tooltip says what the clear waits on, by name ("Stage 3: Needs: races open
  12/20, Sponsor Race 3 (Stage 3); Races won: 7"), and the game's DVDs and covers for the stage.
- **Options** - a button per seed option the pack reads, as "name: value" (Race Sanity, Stage Exit Checks,
  Per-Race Checks, Hidden Races, SUV Races, Sponsor Races, Performance Part Sanity, Progressive
  Performance Parts). They start at the apworld's defaults and take the room's settings when you connect;
  flipping one changes only what the pack draws. After them the pack's view button, off by default:
  Follow the Game's Offers.
- Next to each card, the stage's unlock items: the race groups, the sponsor slots and the finale. A sponsor
  slot or finale item marked "!" is one a stage's clear needs and you do not hold: one to hint. A sponsor
  slot's tooltip says whether its stage's clear needs it and which races it opens with each sponsor, or
  with the sponsor you signed once the game reports it.
- **Room** - beside the status icon, what the game client publishes once it runs: **NOW** (stage, signed
  sponsor, activity, area, car, the car's visual stars, SUV or not, cash; badge: the stage), **OFR** (the
  races the game offers and the received races it leaves out, the stage's offer quota, what blocks the
  offer list; badge: races offered, red while blocked) and **RCE** (the race in progress: race, phase,
  leg; badge: the leg of a multi-leg race). The current stage's card says "(current)".
- **Stats** - a tab beside Bayview and Career: the room row's fields as a list, with the race's lap, place
  and time and the car's position, heading and speed. A field shows "-" until the client has sent it.
- **Performance parts** - the part items you hold, in the form your seed uses: a count per category for
  progressive parts or one item per part, for every car or per car. Each category has its own colour; an
  individual part's badge is its place in its category, and a part you do not hold is dimmed.

Logic follows the apworld's rules and is stated in items held, not races won.

Hints on your own checks highlight their pin or board section by the hint's priority.

**Available means in logic, not on the map right now.** The game shows only a few races of each type at
once (the Offers tooltip gives the stage's quota) and brings in the next as races of that type are won. So
a race the tracker shows as available, or one a hint points to, may appear only after you win others of
its type.

## Use

1. Install PopTracker 0.32 or newer and put the pack's zip in its `packs` folder.
2. Load **Need for Speed: Underground 2 (Archipelago)**, variant *Map tracker (Archipelago)*.
3. Click **AP** in the toolbar and enter the server (`archipelago.gg:12345`), your slot name and the
   password, if any.

The pack needs a room generated by an apworld with tracker support. For a room without tracker data the
status icon at the top of the panel shows a warning and says so, and the pins are drawn without logic. Each pack release
names the apworld release it was built for.

## Licence

The pack's code and data are under the MIT licence (`LICENSE`).

`images/map.png` is not: it is the game's own `TRACKMAP4000` map texture, extracted from the retail
game, and is not covered by the licence.
