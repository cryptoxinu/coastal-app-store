import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from tools.ci import public_check


def png(*extra: tuple[bytes, bytes], after: bytes = b"") -> bytes:
    chunks = [(b"IHDR", b"\0" * 13), *extra, (b"IDAT", b"pixels"), (b"IEND", b"")]
    return public_check.PNG + b"".join(len(d).to_bytes(4, "big") + k + d + b"\0" * 4 for k, d in chunks) + after


def webp(*extra: tuple[bytes, bytes], flags: int = 0x10, after: bytes = b"") -> bytes:
    chunks = [(b"VP8X", bytes([flags]) + b"\0" * 9), (b"ALPH", b"odd"), (b"VP8 ", b"pixels"), *extra]
    body = b"".join(k + len(d).to_bytes(4, "little") + d + b"\0" * (len(d) % 2) for k, d in chunks)
    return b"RIFF" + (len(body) + 4).to_bytes(4, "little") + b"WEBP" + body + after


def segment(marker: int, data: bytes) -> bytes:
    return bytes([0xFF, marker]) + (len(data) + 2).to_bytes(2, "big") + data


JFIF = segment(0xE0, b"JFIF\0\1\2\0\0\1\0\1\0\0")


def jpeg(*extra: bytes, start: bytes = JFIF, after: bytes = b"") -> bytes:
    """Two scans, with an escaped FF and a restart marker inside the first."""
    scans = segment(0xDA, b"one") + b"a\xff\0b\xff\xd0c" + segment(0xC4, b"table") + segment(0xDA, b"two") + b"d"
    color = segment(0xE2, b"ICC_PROFILE\0\1\1color") + segment(0xEE, b"Adobe\0d")
    return b"\xff\xd8" + start + b"".join(extra) + color + segment(0xDB, b"q") + segment(0xC0, b"f") + scans + b"\xff\xd9" + after


EXIF, XMP = b"Exif\0\0somewhere", b"http://ns.adobe.com/xap/1.0/\0<x/>"
DIRTY = {
    "a.png": (png((b"tEXt", b"who"), (b"eXIf", b"where"), after=b"more"), png(), ["tEXt", "eXIf", "data after the picture"]),
    "a.webp": (webp((b"EXIF", b"where"), (b"XMP ", b"who"), flags=0x1C, after=b"more"), webp(), ["EXIF", "XMP", "data after the picture"]),
    "a.jpg": (jpeg(segment(0xE1, EXIF), segment(0xE1, XMP), segment(0xED, b"Photoshop 3.0\0"), segment(0xFE, b"who"),
                   segment(0xE2, b"MPF\0"), after=b"\xff\xd8preview"), jpeg(), ["APP1", "APP2", "APP13", "comment", "data after the picture"]),
    # A small copy of the picture before it was cropped.
    "thumbnail.jpeg": (jpeg(start=segment(0xE0, b"JFIF\0\1\2\0\0\1\0\1\1\1rgb")), jpeg(start=b""), ["APP0"]),
}


class PictureTests(unittest.TestCase):
    def test_every_picture_type_is_read_whatever_it_is_called(self) -> None:
        for name, (dirty, clean, labels) in DIRTY.items():
            for called in (name, "renamed.bin"):
                with self.subTest(name, called=called):
                    self.assertEqual(list(public_check.problems(called, clean)), [])
                    (found,) = public_check.problems(called, dirty)
                    self.assertEqual(set(found.removeprefix("picture metadata ").split(", ")), set(labels))

    def test_strip_removes_only_metadata(self) -> None:
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            subprocess.run(["git", "init", "--quiet"], cwd=root, check=True)
            for name, (dirty, _, _) in DIRTY.items():
                (root / name).write_bytes(dirty)
            (root / "notes.md").write_text("Nothing to strip.")
            with patch.object(public_check, "ROOT", root), patch("sys.argv", ["public_check.py", "--strip"]), patch("builtins.print"):
                public_check.main()
            for name, (_, clean, _) in DIRTY.items():
                self.assertEqual((root / name).read_bytes(), clean, name)
            self.assertEqual((root / "notes.md").read_text(), "Nothing to strip.")

    def test_pictures_it_cannot_vouch_for_fail(self) -> None:
        for name, data in {
            "cut.png": png()[:-20], "cut.webp": webp()[:-4], "cut.jpg": jpeg()[:-2], "moving.webp": webp((b"ANMF", b"frame")),
            "a.heic": b"\0\0\0\x18ftypheic", "clip.bin": b"\0\0\0\x18ftypqt  ", "a.gif": b"GIF89a", "a.tif": b"II*\0", "a.jpg": b"not a picture",
        }.items():
            with self.subTest(name):
                self.assertEqual(len(list(public_check.problems(name, data))), 1)

    def test_padding_before_a_jpeg_marker(self) -> None:
        self.assertEqual(list(public_check.problems("a.jpg", jpeg(b"\xff\xff"))), [])


class PublicCheckTests(unittest.TestCase):
    def test_local_board_test_flag_cannot_enter_build_inputs(self) -> None:
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            subprocess.run(["git", "init", "--quiet"], cwd=root, check=True)
            project = "ios/Coastal.xcodeproj/project.pbxproj"
            (root / ".gitignore").write_text("*.xcodeproj/\n")
            files = [
                "ios/included.yml",
                ".github/actions/build/action.yml",
                "tools/build.sh",
                "Package.swift",
                project,
            ]
            for name in files:
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(b"-DCOASTAL_" + b"BOARD_TEST")
            subprocess.run(["git", "add", "--force", "--", project], cwd=root, check=True)
            with patch.object(public_check, "ROOT", root), self.assertRaises(SystemExit) as failure:
                public_check.main()
            for name in files:
                self.assertIn(name, str(failure.exception))
