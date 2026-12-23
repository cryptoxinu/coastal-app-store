#!/usr/bin/env python3
"""Fails when a tracked file holds something that must not be public: signing material, a personal path, an email,
a real team ID, a recorded route, or a picture that still carries metadata. Standard library only.

  python3 tools/ci/public_check.py           check every tracked or new file
  python3 tools/ci/public_check.py --strip   first remove metadata from the pictures, leaving the pixels as they are

A photo that is turned only by its metadata lies on its side after --strip. Save it upright first.
"""
import pathlib, re, subprocess, sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
BANNED_FILE = re.compile(r'(?i)\.(p8|p12|pfx|pem|key|cer|crt|jks|keystore|mobileprovision|provisionprofile|gpx|fit|tcx|kml|kmz|ipa)$'
                         r'|(^|/)(\.env(\..+)?|\.dev\.vars|google-services\.json|GoogleService-Info\.plist)$')
BOARD_TEST_FLAG_USERS = {
    'ios/Coastal/Accessories.swift', 'ios/Coastal/BoardSession.swift', 'ios/Coastal/Dashboard.swift',
    'ios/Coastal/RideModes.swift', 'docs/ROADMAP.md', 'tools/ci/public_check.py',
}
TEXT_RULES = {
    'a personal path': re.compile(r'/(Users|home)/(?!runner\b)[A-Za-z][\w.-]+/'),
    'an email address': re.compile(r"[\w.+-]+@(?!(?:[\w-]+\.)*(?:example\.(?:org|com)|users\.noreply\.github\.com)\b)[\w-]+\.(?:com|net|org|io|dev|me|app|health)\b"),
    'an Apple team ID': re.compile(r'DEVELOPMENT_TEAM["\s]*[:=]\s*"?[A-Z0-9]{10}\b'),
    'a private key': re.compile(r'-----BEGIN [A-Z ]*PRIVATE KEY-----'),
    'a private host': re.compile(r'(?i)\b[\w-]+\.(ts\.net|workers\.dev)\b'),
}
PNG = b'\x89PNG\r\n\x1a\n'
# Parts that change how a picture looks. Anything else is metadata.
PNG_CHUNKS = {b'IHDR', b'PLTE', b'tRNS', b'IDAT', b'IEND', b'sRGB', b'gAMA', b'cHRM', b'iCCP', b'sBIT', b'pHYs', b'bKGD'}
WEBP_CHUNKS = {b'VP8 ', b'VP8L', b'VP8X', b'ALPH', b'ICCP'}
JPEG_MARKERS = {*range(0xC0, 0xD0), 0xDA, 0xDB, 0xDC, 0xDD}  # Frames, scans and tables.
JPEG_LABELLED = {0xE0: b'JFIF\0', 0xE2: b'ICC_PROFILE\0', 0xEE: b'Adobe'}  # Density, color profile, color transform.
# Pictures and videos that can carry metadata this check can't read, by name or by first bytes.
UNREADABLE_FILE = re.compile(r'(?i)\.(png|webp|jpe?g|heic|heif|avif|gif|tiff?|bmp|ico|icns|jxl|jp2|dng|psd|mov|mp4|m4v)$')
UNREADABLE = re.compile(rb'GIF8|II\*\0|MM\0\*|8BPS|.{4}ftyp', re.S)


def png_parts(data):
    at, kind = len(PNG), b''
    while kind != b'IEND':
        kind, end = data[at + 4:at + 8], at + 12 + int.from_bytes(data[at:at + 4], 'big')
        if len(kind) < 4 or end > len(data):
            raise ValueError
        yield kind.decode('ascii', 'replace'), data[at:end], kind in PNG_CHUNKS
        at = end
    if at < len(data):
        yield 'data after the picture', data[at:], False


def webp_parts(data):
    at, end = 12, 8 + int.from_bytes(data[4:8], 'little')
    if end > len(data):
        raise ValueError
    while at < end:
        kind, size = data[at:at + 4], int.from_bytes(data[at + 4:at + 8], 'little')
        after = at + 8 + size + size % 2
        if after > end or kind in (b'ANIM', b'ANMF') or (kind == b'VP8X' and size != 10):  # Each frame of an animation has parts of its own.
            raise ValueError
        chunk = data[at:after]
        if kind == b'VP8X':
            chunk = chunk[:8] + bytes([chunk[8] & ~0x0C]) + chunk[9:]  # Stop promising Exif and XMP parts.
        yield kind.decode('ascii', 'replace').strip(), chunk, kind in WEBP_CHUNKS
        at = after
    if end < len(data):
        yield 'data after the picture', data[end:], False


def jpeg_parts(data):
    at = 2
    while data[at:at + 2] != b'\xff\xd9':
        if data[at:at + 2] == b'\xff\xff':  # Padding before a marker.
            at += 1
            continue
        end = at + 2 + int.from_bytes(data[at + 2:at + 4], 'big')
        if data[at:at + 1] != b'\xff' or end < at + 4 or end > len(data):
            raise ValueError
        marker = data[at + 1]
        keep = marker in JPEG_MARKERS
        if marker in JPEG_LABELLED:
            keep = data.startswith(JPEG_LABELLED[marker], at + 4)
        if marker == 0xE0 and data[at + 16:at + 18] != b'\0\0':
            keep = False  # A thumbnail can show what was cropped out.
        if marker == 0xDA:  # The scan runs to the next marker that isn't a restart or an escaped FF.
            scan = re.compile(rb'\xff[^\x00\xd0-\xd7\xff]').search(data, end)
            if not scan:
                raise ValueError
            end = scan.start()
        yield 'comment' if marker == 0xFE else f'APP{marker - 0xE0}' if 0xE0 <= marker < 0xF0 else f'{marker:02X}', data[at:end], keep
        at = end
    yield 'end', data[at:at + 2], True
    if at + 2 < len(data):
        yield 'data after the picture', data[at + 2:], False


def picture(data):
    """(name, bytes, whether it changes how the picture looks) for each part, or None for another kind of file.
    ValueError if the picture is damaged or animated."""
    if data.startswith(PNG):
        return list(png_parts(data))
    if data.startswith(b'RIFF') and data[8:12] == b'WEBP':
        return list(webp_parts(data))
    if data.startswith(b'\xff\xd8'):
        return list(jpeg_parts(data))
    return None


def stripped(data):
    body = b''.join(part for _, part, keep in picture(data) if keep)
    if data.startswith(PNG):
        return PNG + body
    if data.startswith(b'RIFF'):
        return b'RIFF' + (len(body) + 4).to_bytes(4, 'little') + b'WEBP' + body
    return data[:2] + body


def problems(name, data):
    if name not in BOARD_TEST_FLAG_USERS and b'COASTAL_BOARD_TEST' in data:
        yield 'the physical board test build flag must stay local'
    if BANNED_FILE.search(name):
        yield 'signing material, a secret or a recorded route'
    try:
        parts = picture(data)
    except ValueError:
        yield 'a damaged or animated picture, which could hide metadata'
        return
    if parts is not None:
        if extra := sorted({part for part, _, keep in parts if not keep}):
            yield 'picture metadata ' + ', '.join(extra)
    elif UNREADABLE_FILE.search(name) or UNREADABLE.match(data):
        yield 'a picture or video type this check cannot read. Use PNG, WebP or JPEG'
    elif b'\0' not in data:
        text = data.decode('utf-8', 'replace')
        for label, rule in TEXT_RULES.items():
            if rule.search(text):
                yield label


def main():
    names = subprocess.run(['git', 'ls-files', '-z', '--cached', '--others', '--exclude-standard'], cwd=ROOT, check=True, capture_output=True).stdout
    files = [n for n in names.decode().split('\0') if n]
    if not files:
        sys.exit('no files to check')
    if '--strip' in sys.argv[1:]:
        for path in (ROOT / name for name in files if (ROOT / name).is_file()):
            data = path.read_bytes()
            try:
                if any(not keep for _, _, keep in picture(data) or ()):
                    path.write_bytes(stripped(data))
            except ValueError:
                continue  # Reported below.
    # The matching text is never printed, so a leak isn't repeated in a public log.
    found = [f'{name}: {issue}' for name in files if (ROOT / name).is_file() for issue in problems(name, (ROOT / name).read_bytes())]
    if found:
        sys.exit('\n'.join(found))
    print(f'Public check passed ({len(files)} files)')


if __name__ == '__main__':
    main()
