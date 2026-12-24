"""Both apps draw the camo board's wheels at the same points."""
import pathlib, re, unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
NUMBER = re.compile(r'-?\d+(?:\.\d+)?')


def mounts(path, first, second):
    """The two lists of axles in a source file, as numbers and near or far."""
    text = (ROOT / path).read_text()
    found = []
    for name in (first, second):
        body = text.split(name, 1)[1].split('\n)' if path.endswith('.kt') else '\n    ]', 1)[0]
        rows = [row for row in body.splitlines() if 'Axle(' in row]
        found.append([([float(n) for n in NUMBER.findall(row)], 'near: true' in row or 'true' in row) for row in rows])
    return found


class Mounts(unittest.TestCase):
    def test_apps_agree(self):
        phone = mounts('ios/Coastal/BoardArtwork.swift', 'camoTop', 'camoBottom')
        android = mounts('android/app/src/main/kotlin/app/coastal/Axle.kt', 'val top', 'val bottom')
        self.assertEqual([len(side) for side in phone], [4, 4])
        self.assertEqual(phone, android)


if __name__ == '__main__':
    unittest.main()
