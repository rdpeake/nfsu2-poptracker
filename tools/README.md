# Maintaining the pack

Nothing under `tools/`, `tests/` or `data/` ships: `.gitattributes` marks them `export-ignore`.

| path | what it is |
|---|---|
| `tools/board.py`, `tools/make_images.py` | the career board's geometry per variant; draws the item icons, the stage cards and the board images (ImageMagick; run by hand, the images are committed) |
