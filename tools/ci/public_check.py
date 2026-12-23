#!/usr/bin/env python3
"""Fails when a tracked file holds something that must not be public: signing material, a personal path, an email,
a real team ID, a recorded route, or a picture that still carries metadata. Standard library only.

  python3 tools/ci/public_check.py           check every tracked or new file
  python3 tools/ci/public_check.py --strip   first remove metadata from the pictures, leaving the pixels as they are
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
# Chunks that change how a picture looks. Anything else is metadata.
PNG_CHUNKS = {b'IHDR', b'PLTE', b'tRNS', b'IDAT', b'IEND', b'sRGB', b'gAMA', b'cHRM', b'iCCP', b'sBIT', b'pHYs', b'bKGD'}


def png_metadata(data):
    at, extra = len(PNG), set()
    while at + 8 <= len(data):
        size, kind = int.from_bytes(data[at:at + 4], 'big'), data[at + 4:at + 8]
        if kind not in PNG_CHUNKS:
            extra.add(kind.decode('ascii', 'replace'))
        at += 12 + size
    return sorted(extra)


def stripped(data):
    at, kept = len(PNG), [PNG]
    while at + 8 <= len(data):
        end = at + 12 + int.from_bytes(data[at:at + 4], 'big')
        if data[at + 4:at + 8] in PNG_CHUNKS:
            kept.append(data[at:end])
        at = end
    return b''.join(kept)


def problems(name, data):
    if name not in BOARD_TEST_FLAG_USERS and b'COASTAL_BOARD_TEST' in data:
        yield 'the physical board test build flag must stay local'
    if BANNED_FILE.search(name):
        yield 'signing material, a secret or a recorded route'
    if data.startswith(PNG):
        if extra := png_metadata(data):
            yield 'picture metadata ' + ', '.join(extra)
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
        for path in (ROOT / name for name in files if name.lower().endswith('.png')):
            data = path.read_bytes()
            if data.startswith(PNG) and png_metadata(data):
                path.write_bytes(stripped(data))
    # The matching text is never printed, so a leak isn't repeated in a public log.
    found = [f'{name}: {issue}' for name in files if (ROOT / name).is_file() for issue in problems(name, (ROOT / name).read_bytes())]
    if found:
        sys.exit('\n'.join(found))
    print(f'Public check passed ({len(files)} files)')


if __name__ == '__main__':
    main()
