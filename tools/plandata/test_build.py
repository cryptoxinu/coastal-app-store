#!/usr/bin/env python3
"""python3 tools/plandata/test_build.py. Offline: every download is put in the cache first."""
import json, pathlib, sys, tempfile, unittest
from unittest import mock

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import build


def decode(text):
    """Google polyline, five decimals, back to [lon, lat] pairs."""
    points, index, lat, lon = [], 0, 0, 0
    while index < len(text):
        values = []
        for _ in range(2):
            shift = result = 0
            while True:
                byte = ord(text[index]) - 63
                index += 1
                result |= (byte & 31) << shift
                shift += 5
                if byte < 32:
                    break
            values.append(~(result >> 1) if result & 1 else result >> 1)
        lat, lon = lat + values[0], lon + values[1]
        points.append([lon / 1e5, lat / 1e5])
    return points


TRUCK = [[-73.97, 40.68], [-73.96, 40.681]]
FAST = [[-73.95, 40.70], [-73.95, 40.71]]
CORRIDOR = [[-73.99, 40.73], [-73.98, 40.735]]
ROUGH = [[-73.94, 40.72], [-73.93, 40.72]]


class BusyLayerTests(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.cache = pathlib.Path(self.folder.name)
        self.bikes([{'ft_facilit': 'Protected'}, {'ft_facilit': 'Protected', 'grnwy': 'Y'}, {'ft_facilit': 'Conventional'},
                    {'ft_facilit': 'Shared'}, {'ft_facilit': 'Unpaved'}])
        self.table('ratings', [{'oftcode': 'A', 'systemrating': '3', 'inspection': '2026-01-01'}])
        self.table('poor', [{'oftcode': 'A', 'systemrating': '3', 'inspection': '2026-01-01',
                             'the_geom': {'type': 'MultiLineString', 'coordinates': [ROUGH]}}])

    def tearDown(self):
        self.folder.cleanup()

    def write(self, name, value):
        (self.cache / name).write_text(json.dumps(value))

    def table(self, name, rows, count=None):
        self.write(name + '.json', rows)
        self.write(name + '-count.json', [{'count': str(len(rows) if count is None else count)}])

    def bikes(self, lanes, count=None):
        self.write('bike.geojson', {'features': [
            {'properties': {'status': 'Current', **lane}, 'geometry': {'type': 'MultiLineString', 'coordinates': [
                [[-73.9 + i / 100, 40.6], [-73.9 + i / 100, 40.61]]]}} for i, lane in enumerate(lanes)]})
        self.write('bike-count.json', [{'count': str(len(lanes) if count is None else count)}])

    def roads(self):
        self.source('trucks', [TRUCK])
        self.source('fast', [FAST])
        self.source('corridors', [CORRIDOR])

    def source(self, name, lines, rows=None, kind='MultiLineString'):
        features = [{'geometry': {'type': kind, 'coordinates': [line] if kind == 'MultiLineString' else line}} for line in lines]
        self.write(name + '.geojson', {'features': features})
        self.write(name + '-count.json', [{'count': str(len(features) if rows is None else rows)}])

    def test_three_sources_become_one_busy_key(self):
        self.source('trucks', [TRUCK])
        self.source('fast', [FAST], kind='LineString')
        self.source('corridors', [CORRIDOR])
        result = build.streets(self.cache)
        self.assertEqual(sorted(result), sorted(build.LAYERS))
        decoded = [decode(line) for line in result['busy']]
        self.assertEqual(len(decoded), 3)
        # Joining may flip a line's direction. Busy has none.
        for line in (TRUCK, FAST, CORRIDOR):
            self.assertTrue(line in decoded or line[::-1] in decoded, line)

    def test_a_capped_download_fails(self):
        self.source('trucks', [TRUCK], rows=2)
        self.source('fast', [FAST])
        self.source('corridors', [CORRIDOR])
        with self.assertRaisesRegex(ValueError, 'trucks: 1 of 2 rows'):
            build.busy(self.cache)

    def test_an_empty_layer_fails(self):
        self.source('trucks', [TRUCK])
        self.source('fast', [])
        self.source('corridors', [CORRIDOR])
        with self.assertRaisesRegex(ValueError, 'fast: no rows'):
            build.busy(self.cache)

    def test_an_empty_or_capped_bike_or_pavement_feed_fails(self):
        self.roads()
        build.streets(self.cache)
        row = {'oftcode': 'A', 'systemrating': '3', 'inspection': '2026-01-01'}
        for name, write in (('bike', self.bikes), ('ratings', lambda rows, count: self.table('ratings', rows, count)),
                            ('poor', lambda rows, count: self.table('poor', rows, count))):
            for rows, count, message in (([], 0, 'no rows'), ([], 5, '0 of 5 rows'), ([row], 2, '1 of 2 rows')):
                with self.subTest(name, count=count):
                    self.tearDown()
                    self.setUp()
                    self.roads()
                    write(rows, count)
                    with self.assertRaisesRegex(ValueError, f'{name}: {message}'):
                        build.streets(self.cache)

    def test_a_layer_that_lost_its_lines_fails(self):
        self.roads()
        self.table('ratings', [{'oftcode': 'A', 'systemrating': '9', 'inspection': '2026-06-01'}])  # Repaved since.
        with self.assertRaisesRegex(ValueError, 'no lines for poor'):
            build.streets(self.cache)

    def test_the_committed_layers_are_complete(self):
        path = pathlib.Path(__file__).resolve().parents[2] / 'shared/plan-data/PlanStreets.json'
        build.check_layers(json.loads(path.read_text()))

    def test_count_asks_for_the_same_rows(self):
        asked = []
        with mock.patch.object(build, 'fetch', lambda cache, name, url: asked.append(url) or '[{"count": "7"}]'):
            for url in (build.BIKES, build.POOR, build.BUSY['fast']):
                self.assertEqual(build.count(self.cache, 'x', url), 7)
        self.assertEqual([url.split('?')[0] for url in asked],
                         [build.NYC + name + '.json' for name in ('mzxg-pwib', '6yyb-pb25', '5mad-ntua')])
        self.assertIn('systemrating%3C4', asked[1])
        self.assertIn("postvz_sl", build.BUSY['fast'])
        self.write('fast-count.json', [{'count': '7'}])
        self.assertEqual(build.count(self.cache, 'fast', build.BUSY['fast']), 7)


if __name__ == '__main__':
    unittest.main()
