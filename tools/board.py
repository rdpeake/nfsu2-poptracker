"""The career board: a map holding the checks that have no place in the city -
win counts and sponsor slots, one pin per stage and kind - and the
performance parts, in one of three variants by perf_sanity:

    off      no parts band
    career   one pin per shop category
    per_car  a row per garage slot, one pin per category in each

Each variant is its own map and image. `make_images.py` draws them and
`packgen.py` pins them, both from the geometry here.
"""

from __future__ import annotations

STAGES = range(6)
LABEL_WIDTH = 270
COLUMN = 140
HEADER = 70
ROW = 90

ROWS = (
    ("regular_wins", "Race wins"),
    ("url_wins", "URL wins"),
    ("sponsor", "Sponsor races"),
)
CATEGORIES = 9
GARAGE_SLOTS = 5
PARTS_TOP = HEADER + ROW * len(ROWS) + 10

VARIANTS = ("off", "career", "per_car")
MAPS = {"off": "career_off", "career": "career", "per_car": "career_per_car"}

#: the career variant's single row of category pins
CAREER_Y = PARTS_TOP + 40
#: the per_car variant: category labels on a header line, then a row per car
CAR_LABELS_Y = PARTS_TOP + 22
CAR_TOP = PARTS_TOP + 44
CAR_ROW = 56

WIDTH = LABEL_WIDTH + COLUMN * len(STAGES)
HEIGHTS = {
    "off": PARTS_TOP,
    "career": PARTS_TOP + 110,
    "per_car": CAR_TOP + CAR_ROW * GARAGE_SLOTS + 8,
}


def image(variant: str) -> str:
    """The pack-relative path of a variant's board image."""
    return f"images/{MAPS[variant]}.png"


def column_x(stage: int) -> int:
    """The x of a stage column's centre."""
    return LABEL_WIDTH + COLUMN * stage + COLUMN // 2


def row_y(row: int) -> int:
    """The y of a row's centre."""
    return HEADER + ROW * row + ROW // 2


def part_x(index: int) -> int:
    """The x of the index-th category's pins in the parts band."""
    return LABEL_WIDTH + (WIDTH - LABEL_WIDTH) * (2 * index + 1) // (2 * CATEGORIES)


def car_y(slot: int) -> int:
    """The y of garage slot `slot`'s (0-based) row of pins."""
    return CAR_TOP + CAR_ROW * slot + CAR_ROW // 2


def row_index(key: str) -> int:
    return [k for k, _ in ROWS].index(key)
