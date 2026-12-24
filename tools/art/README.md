# Board pictures

Every board picture in the apps is made here. The boards are modeled in Python from general sizes, painted with patterns made from math and noise, and rendered with Blender's Cycles. Nothing is traced, scanned or textured from a photo, and no picture carries a maker's logo, name or graphic. If a picture needs to change, change the model and render it again. Don't edit the picture.

| File | What it does |
| --- | --- |
| `boards.py` | Each board's sizes and colors |
| `shape.py` | Outlines, lofts, lathed parts and tubes |
| `paint.py` | Wood, stripes and camouflage |
| `render.py` | Builds the board, lights it and renders it |
| `finish.py` | Writes the finished pictures into both apps |
| `test_mounts.py` | Checks that both apps put the camo wheels in the same places |

## Make the pictures

Blender runs on GitHub, in the Art workflow. Each picture is its own job and takes a few minutes.

```sh
gh workflow run art.yml                               # what ships: 1536 wide
gh workflow run art.yml -f width=768 -f samples=64    # a quick look
gh run download <run id> -D renders -p 'art-*'
mkdir all && mv renders/*/* all/
pip install numpy pillow
python tools/art/finish.py all
python tools/ci/public_check.py --strip
```

Look at every picture on `#0C0D0F` and `#1B1C1E`, large and at widget size, before you commit it.

## The orange camo board

Riders pick its wheel size, wheel color and pulley, so it is rendered in layers: the deck, the trucks, one near and one far wheel for each side, and a pulley. A wheel is a white picture that the app multiplies by the wheel color, plus its core and highlights. The app draws the layers from back to front.

The render writes `mounts-top.json` and `mounts-under.json`, which say where each wheel goes in the apps' 700-unit picture. If they change, copy the numbers into `ios/Coastal/BoardArtwork.swift` and `android/app/src/main/kotlin/app/coastal/Axle.kt`.
