import json
import unittest
from anyway.core import Coordinate
from anyway.faults import FaultPlan, WriteLog
from anyway.geofence import Session


class FaultTests(unittest.TestCase):
    def test_intersections_and_resume(self):
        freeze = FaultPlan("freeze", start=1, duration=2, count=2)
        self.assertEqual([freeze.window(x) for x in [0, 1, 2.99, 3, 5, 7, 9]], [None, 0, 0, None, 1, None, None])
        self.assertEqual(freeze.step(0, 9), 5)
        self.assertEqual(freeze.step(1.5, 6), 2)
        self.assertEqual(freeze.step(2.5, 3.25), .25)
        skip = FaultPlan("skip", start=1, duration=2)
        self.assertEqual(skip.step(0, 4), 4)
        p = Coordinate(0, 0)
        self.assertIsNone(skip.decide(p, 0, 1, 42, True).attempted)
        self.assertEqual(skip.decide(p, 2.5, 3, 42, True).attempted, p)
        for args in [dict(seed=-1), dict(count=0), dict(offset=float("inf")), dict(interval=.1),
                     dict(start=.5), dict(duration=301), dict(mode="unknown")]:
            with self.assertRaises(ValueError):
                FaultPlan(**args)
        with self.assertRaises(ValueError):
            skip.check_backend("harmony")
        FaultPlan().check_backend("harmony")

    def test_shared_vectors_and_telemetry(self):
        point = Coordinate(0, 0)
        for mode, latitude, longitude in [("spike", -.00026941764945970724, -.000014292366415702418),
                                           ("coarse", .00013488745669855743, -.00002450446714874488)]:
            plan = FaultPlan(mode)
            decision = plan.decide(point, 2, 5, 42)
            self.assertAlmostEqual(decision.attempted.latitude, latitude, places=12)
            self.assertAlmostEqual(decision.attempted.longitude, longitude, places=12)
            self.assertEqual(plan.decide(point, 2, 5, 42), decision)
            self.assertEqual(plan.decide(point, 2, 5, 42, True).attempted, point)
            self.assertNotEqual(plan.decide(point, 2, 5, 43), decision)
        skipped = plan.decide(point, 3, 5, 42)
        log = WriteLog()
        log.record(Session("D", "route"), skipped.record(42, "skipped"))
        row = json.loads(log.export())["writes"][0]
        self.assertIsNone(row["attempted"])
        self.assertEqual(row["effect"], "coarse")
        self.assertEqual(row["theoretical"]["latitude"], 0)
