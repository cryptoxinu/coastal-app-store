"""Turns finished renders into the apps' picture files.

  python tools/art/finish.py DIR    DIR holds the pictures and mounts-*.json from render.py
"""
import json, pathlib, sys
import numpy as np
from PIL import Image

ROOT = pathlib.Path(__file__).resolve().parents[2]
PHONE = ROOT / 'ios/Coastal/Assets.xcassets'
WIDGETS = ROOT / 'ios/Widgets/Assets.xcassets'
CHECK = ROOT / 'ios/CoastalCheck/App/Assets.xcassets'
ANDROID = ROOT / 'android/app/src/main/res/drawable-nodpi'
STOCK = 'mini-s', 'mini-x', 'dual-plus', 'plus', 'stealth'


def smaller(image, width):
    """Resized without dark fringes: colors are weighted by how solid they are."""
    if image.width == width:
        return image
    size = width, round(image.height * width / image.width)
    return image.convert('RGBa').resize(size, Image.LANCZOS).convert('RGBA')


def tidy(image):
    """Clears hidden colors and drops the last bit of each color, which nobody can see, so the file packs tighter."""
    a = np.array(image.convert('RGBA'))
    a[..., :3] = a[..., :3] // 2 * 2 + (a[..., :3] > 253)
    a[a[..., 3] == 0] = 0
    return Image.fromarray(a)


def save_ios(image, name, catalog):
    folder = catalog / f'{name}.imageset'
    folder.mkdir(exist_ok=True)
    tidy(image).save(folder / f'{name}.png', optimize=True)
    contents = {'images': [{'filename': f'{name}.png', 'idiom': 'universal'}], 'info': {'author': 'xcode', 'version': 1}}
    if not (folder / 'Contents.json').exists():
        (folder / 'Contents.json').write_text(json.dumps(contents, indent=2) + '\n')


def save_android(image, name):
    image.save(ANDROID / f"{name.lower().replace('-', '_')}.webp", quality=86, alpha_quality=95, method=6)


def on_top(core, shine):
    """What covers the tinted tire: the core as it is, and the tire's highlights as see-through white."""
    core, shine = (np.array(i.convert('RGBA')).astype(float) / 255 for i in (core, shine))
    glint = shine[..., :3].max(2)
    light = shine[..., :3] / np.maximum(glint, 1 / 255)[..., None]
    a = shine[..., 3] * glint
    alpha = np.clip(a + core[..., 3], 0, 1)
    color = (light * a[..., None] + core[..., :3] * core[..., 3:]) / np.maximum(alpha, 1 / 255)[..., None]
    return Image.fromarray((np.dstack([np.clip(color, 0, 1), alpha]) * 255 + .5).astype(np.uint8))


def main():
    source = pathlib.Path(sys.argv[1])

    def read(name):
        return Image.open(source / f'{name}.png').convert('RGBA')

    def both(image, name):
        save_ios(image, name, PHONE)
        save_android(image, name)
    for view in ('top', 'under'):
        for board in STOCK:
            image, name = read(f'{board}-{view}'), f'Board-{board}-{view}'
            both(image, name)
            save_ios(smaller(image, 600), name, CHECK)
            if view == 'top':
                save_ios(smaller(image, 768), name, WIDGETS)
        both(read(f'camo-{view}'), f'Look-orange-camo-{view}')
        both(read(f'camo-{view}-trucks'), f'Look-orange-camo-{view}-trucks')
        for where in ('near', 'far'):
            wheel = f'wheel-{view}-{where}'
            both(read(f'{wheel}-body'), f'Look-{wheel}')
            both(on_top(read(f'{wheel}-core'), read(f'{wheel}-shine')), f'Look-{wheel}-core')
    both(read('pulley'), 'Look-pulley')


if __name__ == '__main__':
    main()
