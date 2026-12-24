#!/usr/bin/env python3
"""Puts a short caption above each iPhone picture, at the exact size the App Store takes. Needs Pillow.

  python3 tools/store/frame.py <xcresult export folder> <output folder> [font file]

Reads the manifest that `xcresulttool export attachments` writes. Leaves the plain pictures beside the captioned ones.
"""
import json, pathlib, sys
from PIL import Image, ImageDraw, ImageFont

SIZE = (1320, 2868)  # iPhone 6.9-inch, portrait.
ROAD, INK, LINE = '#0C0D0F', '#FFFFFF', '#3A3C40'
CAPTIONS = {
    '1-board': 'See what’s left\nbefore you go',
    '2-ride': 'Record every ride',
    '3-plan': 'Skate, then\ntake the train',
    '4-follow': 'Follow the trip\nturn by turn',
    '5-ride-map': 'Look back\nat the route',
    '6-setup': 'Match your\nwheels and pulley',
}
FONT = '/System/Library/Fonts/SFNSRounded.ttf'


def framed(shot, caption, font):
    canvas = Image.new('RGB', SIZE, ROAD)
    draw = ImageDraw.Draw(canvas)
    draw.multiline_text((SIZE[0] / 2, 270), caption, font=font, fill=INK, anchor='mm', align='center', spacing=14)
    width = 1096
    height = round(width * shot.height / shot.width)
    left, top, radius = (SIZE[0] - width) // 2, 450, 128
    scale = 4  # Drawn larger and shrunk, so the corners are smooth.
    mask = Image.new('L', (width * scale, height * scale), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, width * scale - 1, height * scale - 1), radius * scale, fill=255)
    edge = Image.new('L', ((width + 8) * scale, (height + 8) * scale), 0)
    ImageDraw.Draw(edge).rounded_rectangle((0, 0, edge.width - 1, edge.height - 1), (radius + 4) * scale, fill=255)
    canvas.paste(LINE, (left - 4, top - 4), edge.resize((width + 8, height + 8), Image.LANCZOS))
    canvas.paste(shot.resize((width, height), Image.LANCZOS), (left, top), mask.resize((width, height), Image.LANCZOS))
    return canvas


def main(source, out, font=FONT):
    source, out = pathlib.Path(source), pathlib.Path(out)
    typeface = ImageFont.truetype(font, 116)
    try:
        typeface.set_variation_by_name('Bold')
    except OSError:
        pass  # A font with one weight.
    (out / 'plain').mkdir(parents=True, exist_ok=True)
    missing = set(CAPTIONS)
    for test in json.loads((source / 'manifest.json').read_text()):
        for item in test['attachments']:
            name = item['suggestedHumanReadableName'].split('_')[0]
            if not item['exportedFileName'].endswith('.png'):
                continue
            shot = Image.open(source / item['exportedFileName']).convert('RGB')
            if shot.size != SIZE:
                sys.exit(f'{name} is {shot.size}, not {SIZE}.')
            shot.save(out / 'plain' / f'{name}.png')
            if name in CAPTIONS:
                framed(shot, CAPTIONS[name], typeface).save(out / f'{name}.png')
                missing.discard(name)
    if missing:
        sys.exit('Missing: ' + ', '.join(sorted(missing)))


if __name__ == '__main__':
    main(*sys.argv[1:])
