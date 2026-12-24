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

    def test_pulleys_are_the_same_color(self):
        phone = (ROOT / 'ios/Coastal/Colors.swift').read_text()
        android = (ROOT / 'android/app/src/main/kotlin/app/coastal/Axle.kt').read_text()
        for name in ('brass', 'steel', 'redPulley'):
            ios = re.search(rf'let {name} = rgb\(0x(\w{{6}})\)', phone)[1].lower()
            self.assertEqual(ios, re.search(rf'val {name} = Color\(0xff(\w{{6}})\)', android)[1].lower(), name)


if __name__ == '__main__':
    unittest.main()
