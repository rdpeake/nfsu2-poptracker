#!/usr/bin/env python3
"""Draw the pack's own images with ImageMagick: the item icons, the stage
cards and the career board's variants (`board.py`).

    python3 tools/make_images.py   # writes images/icons, images/stages, images/career*.png

`images/map.png` is not drawn here: it is the game's map texture, exported
with the data.
"""

from __future__ import annotations

import shutil
import subprocess
import sys
from pathlib import Path

TOOLS = Path(__file__).resolve().parent
PACK = TOOLS.parent
sys.path.insert(0, str(TOOLS))

import board  # noqa: E402

FONT_CANDIDATES = (
    "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
    "/usr/share/fonts/TTF/DejaVuSans-Bold.ttf",
)
ICON = 48

#: icon file stem -> (label, background)
ICONS = {
    "circuit": ("CIR", "#2f6fbf"),
    "sprint": ("SPR", "#2e9e5b"),
    "streetx": ("SX", "#d4761c"),
    "drag": ("DRG", "#c43a31"),
    "drift": ("DFT", "#8a4fb0"),
    "sponsor": ("SPN", "#b8962a"),
    "slot1": ("S1", "#1f8a80"),
    "slot2": ("S2", "#1f8a80"),
    "slot3": ("S3", "#1f8a80"),
    "finale": ("FIN", "#a3192b"),
    # A colour per part category, so a part item says its category at any size.
    "part0": ("WT", "#8a6d3b"),
    "part1": ("TRN", "#3b7dd8"),
    "part2": ("NOS", "#18a0b8"),
    "part3": ("ENG", "#d04a3a"),
    "part4": ("TRB", "#e08a1e"),
    "part5": ("SUS", "#3f9e4a"),
    "part6": ("BRK", "#9c4fc4"),
    "part7": ("ECU", "#c9b22c"),
    "part8": ("TIR", "#d0508a"),
    "car1": ("C1", "#20262c"),
    "car2": ("C2", "#20262c"),
    "car3": ("C3", "#20262c"),
    "car4": ("C4", "#20262c"),
    "car5": ("C5", "#20262c"),
    "status_ok": ("AP", "#2e9e5b"),
    "status_warn": ("!", "#c43a31"),
    "career_live": ("NOW", "#2f6fbf"),
    "career_offers": ("OFR", "#b8962a"),
    "career_race": ("RCE", "#2e9e5b"),
}


def imagemagick() -> str:
    for name in ("magick", "convert", "convert-im6.q16"):
        path = shutil.which(name)
        if path:
            return path
    raise SystemExit("! ImageMagick is not installed (magick / convert)")


def font() -> str:
    for path in FONT_CANDIDATES:
        if Path(path).exists():
            return path
    raise SystemExit("! no DejaVu Sans Bold font found")


def run(args: list[str]) -> None:
    subprocess.run(args, check=True)


def icon(tool: str, font_path: str, out: Path, label: str, colour: str) -> None:
    size = {1: 30, 2: 22, 3: 16}.get(len(label), 14)
    run([tool, "-size", f"{ICON}x{ICON}", "xc:none",
         "-fill", colour, "-stroke", "#101010", "-strokewidth", "2",
         "-draw", f"roundrectangle 1,1 {ICON - 2},{ICON - 2} 8,8",
         "-font", font_path, "-pointsize", str(size), "-fill", "white", "-stroke", "none",
         "-gravity", "center", "-annotate", "+0+0", label,
         "PNG32:" + str(out)])


def stage_card(tool: str, font_path: str, out: Path, stage: int) -> None:
    """A stage's card: its number at the top, the bottom left free for the
    badge (races opened / target)."""
    run([tool, "-size", f"{ICON}x{ICON}", "xc:none",
         "-fill", "#e0e0e0", "-stroke", "#101010", "-strokewidth", "2",
         "-draw", f"roundrectangle 1,1 {ICON - 2},{ICON - 2} 8,8",
         "-font", font_path, "-pointsize", "22", "-fill", "#202020", "-stroke", "none",
         "-gravity", "north", "-annotate", "+0+2", f"S{stage}",
         "PNG32:" + str(out)])


def career_board(tool: str, font_path: str, out: Path, variant: str) -> None:
    height = board.HEIGHTS[variant]
    args = [tool, "-size", f"{board.WIDTH}x{height}", "xc:#1b1f24",
            "-font", font_path, "-stroke", "none"]
    for stage in board.STAGES:
        x = board.column_x(stage)
        args += ["-fill", "#262c33", "-draw",
                 f"rectangle {x - board.COLUMN // 2 + 4},{board.HEADER - 6} "
                 f"{x + board.COLUMN // 2 - 4},{board.PARTS_TOP - 8}"]
        args += ["-fill", "#e0e0e0", "-pointsize", "26", "-gravity", "northwest",
                 "-annotate", f"+{x - 50}+{20}", f"Stage {stage}"]
    for row, (_key, label) in enumerate(board.ROWS):
        y = board.row_y(row)
        args += ["-fill", "#e0e0e0", "-pointsize", "22", "-gravity", "northwest",
                 "-annotate", f"+16+{y - 14}", label]
    if variant != "off":
        args += ["-fill", "#262c33", "-draw",
                 f"rectangle {board.LABEL_WIDTH + 4},{board.PARTS_TOP} "
                 f"{board.WIDTH - 4},{height - 8}"]
    if variant == "career":
        args += ["-fill", "#e0e0e0", "-pointsize", "22", "-gravity", "northwest",
                 "-annotate", f"+16+{board.CAREER_Y - 14}", "Performance parts"]
        args += category_labels(board.CAREER_Y + 26)
    if variant == "per_car":
        args += ["-fill", "#e0e0e0", "-pointsize", "22", "-gravity", "northwest",
                 "-annotate", f"+16+{board.CAR_LABELS_Y - 14}", "Performance parts"]
        args += category_labels(board.CAR_LABELS_Y - 9)
        for slot in range(board.GARAGE_SLOTS):
            args += ["-fill", "#e0e0e0", "-pointsize", "20", "-gravity", "northwest",
                     "-annotate", f"+40+{board.car_y(slot) - 12}", f"Car {slot + 1}"]
    run(args + ["PNG24:" + str(out)])


def category_labels(top: int) -> list[str]:
    """The category names centred over their pins, their tops at `top`."""
    args = []
    for index in range(board.CATEGORIES):
        label = ICONS[f"part{index}"][0]
        args += ["-fill", "#b0b0b0", "-pointsize", "16", "-gravity", "northwest",
                 "-annotate", f"+{board.part_x(index) - 8 * len(label) // 2 - 4}+{top}",
                 label]
    return args


def main() -> int:
    if len(sys.argv) > 1:
        print(__doc__)
        return 0 if sys.argv[1] in ("-h", "--help") else 2
    tool = imagemagick()
    font_path = font()
    icons = PACK / "images" / "icons"
    stages = PACK / "images" / "stages"
    icons.mkdir(parents=True, exist_ok=True)
    stages.mkdir(parents=True, exist_ok=True)
    for stem, (label, colour) in ICONS.items():
        icon(tool, font_path, icons / f"{stem}.png", label, colour)
    for stage in board.STAGES:
        stage_card(tool, font_path, stages / f"stage{stage}.png", stage)
    for variant in board.VARIANTS:
        career_board(tool, font_path, PACK / board.image(variant), variant)
    # The Stats tab's items: their text is the badge.
    run([tool, "-size", "4x4", "xc:none", "PNG32:" + str(icons / "blank.png")])
    # The option buttons' items: their text is the badge, and PopTracker takes a
    # click only on the drawn image, so the image spans the whole button.
    run([tool, "-size", "250x16", "xc:none", "PNG32:" + str(icons / "text_line.png")])
    print(f"wrote {len(ICONS)} icons, {len(board.STAGES)} stage cards and "
          f"{len(board.VARIANTS)} career boards")
    return 0


if __name__ == "__main__":
    sys.exit(main())
