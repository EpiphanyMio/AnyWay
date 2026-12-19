from pathlib import Path
import unittest

from anyway import gpx
from anyway.core import Coordinate


class GPXTests(unittest.TestCase):
    def test_segments_are_not_joined(self):
        fixture = Path(__file__).resolve().parents[2] / "tests/fixtures/segments.gpx"
        doc = gpx.decode(fixture.read_bytes())
        self.assertEqual([len(s) for s in doc.segments], [1, 2, 3, 1])
        self.assertTrue(doc.has_metadata)
        self.assertEqual(doc.selected(0), [Coordinate(-90, 180)])
        with self.assertRaises(ValueError):
            doc.selected(1)
        points = doc.selected(1, allow_return=True)
        self.assertEqual(points, [Coordinate(1.1234567891, 179.998), Coordinate(2, -179.998)])
        self.assertEqual(len(doc.selected(2)), 3)
        self.assertEqual(gpx.decode(gpx.encode(doc.segments)).segments, doc.segments)

    def test_limits_and_invalid_data(self):
        for raw in [b'<gpx><rte><rtept lat="91" lon="0"/></rte></gpx>',
                    b'<gpx><rte><rtept lat="0" lon="nan"/></rte></gpx>',
                    b'<gpx version="1.0"/>', b'<gpx/>', b'<gpx><wpt lat="1" lon="1"/></gpx>',
                    b'<gpx><rte><rtept/></rte></gpx>', b'<gpx><rte></rte></gpx>',
                    b'<!DOCTYPE gpx [<!ENTITY test "no">]><gpx/>', b'\0', b'x' * (gpx.MAX_BYTES + 1),
                    b'<gpx><rte>' + b'<rtept lat="1" lon="2"/>' * 10001 + b'</rte></gpx>']:
            with self.assertRaises(ValueError):
                gpx.decode(raw)
        points = [Coordinate(0, 0)] * 10000
        self.assertEqual(len(gpx.decode(gpx.encode([points])).segments[0]), 10000)
        with self.assertRaises(ValueError):
            gpx.encode([points, points])
