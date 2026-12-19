import math
import unittest

from anyway.core import Coordinate, generate_track, route_length


class LoopTests(unittest.TestCase):
    def test_length_and_direction_across_dateline_and_poles(self):
        for start in [Coordinate(0, 179.9999), Coordinate(89.9999, 179.9), Coordinate(-90, -160)]:
            end = start.moved(60, 0)
            for length in (200, 400, 1000, 100000):
                with self.subTest(start=start, length=length):
                    for side in ("left", "right"):
                        route = generate_track(start, end, side, length)
                        self.assertEqual((route[0], route[1], route[-1]), (start, end, start))
                        self.assertEqual(len(route), 99)
                        self.assertAlmostEqual(route_length(route), length, delta=.01)
                        if start.latitude == 0:
                            self.assertEqual(route[50].latitude > 0, side == "left")

    def test_degenerate_loops_never_generate(self):
        start = Coordinate(30, 40)
        for length in (0, 100, 199.99, 200, 100001, math.inf, math.nan):
            with self.assertRaises(ValueError):
                generate_track(start, start.moved(100, 0), "left", length)
        self.assertEqual(len(generate_track(start, start.moved(3, 0), "left", 10)), 99)
