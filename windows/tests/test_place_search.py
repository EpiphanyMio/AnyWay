import io
import json
import unittest
from unittest.mock import Mock

from anyway.core import Coordinate
from anyway.place_search import PlaceService, SearchRequests, coordinate_query


def response(*features):
    return io.BytesIO(json.dumps({"features": [
        {"geometry": {"coordinates": [2.321, 48.847]}, "properties": {"name": name, "osm_value": kind}}
        for name, kind in features]}).encode())


class PlaceSearchTests(unittest.TestCase):
    def test_coordinates_never_leave_machine(self):
        fetch = Mock(side_effect=AssertionError("network"))
        service = PlaceService(fetch=fetch)
        for text, expected in [(" -90 , 180 ", (-90, 180)), ("+90， -180", (90, -180)),
                               (".25, +1.5e1", (.25, 15)), ("0,0", (0, 0))]:
            self.assertEqual(service.search(text)[0]["point"], Coordinate(*expected))
        for text in ("91,0", "116,39", "NaN, 0", "1, -Inf", ",", "2,3,4", "1.2 30", "3,",
                     "1e999,1", "-0.5,broken", "1,181", "45;7", "latitude=10"):
            with self.subTest(text=text), self.assertRaises(ValueError):
                service.search(text)
        fetch.assert_not_called()
        self.assertIsNone(coordinate_query("12 Main St, Boston"))

    def test_order_categories_and_cache(self):
        fetch = Mock(return_value=response(("Museum", "museum"), ("University", "university")))
        service = PlaceService(fetch=fetch, clock=lambda: 10)
        places = service.search("Central")
        self.assertEqual([x["name"] for x in places], ["Museum", "University"])
        self.assertEqual(places[0]["point"], Coordinate(48.847, 2.321))
        self.assertEqual(service.search(" central "), places)
        with self.assertRaises(ValueError):
            service.search("Another")
        self.assertEqual(fetch.call_count, 1)
        self.assertEqual(fetch.call_args.kwargs["timeout"], 8)

    def test_empty_failure_and_malformed_results(self):
        self.assertEqual(PlaceService(fetch=Mock(return_value=response())).search("Station"), [])
        with self.assertRaises(TimeoutError):
            PlaceService(fetch=Mock(side_effect=TimeoutError())).search("Station")
        for bad in (b'{}', b'{"features":[null]}', b'x' * 524289):
            with self.assertRaises(ValueError):
                PlaceService(fetch=Mock(return_value=io.BytesIO(bad))).search("Station")

    def test_invalidated_success_and_error_are_ignored(self):
        requests = SearchRequests()
        previous = requests.begin()
        current = requests.begin()
        received = []
        for token, data in [(current, "latest"), (previous, "stale"), (previous, "timeout")]:
            requests.deliver(token, received.append, data)
        self.assertEqual(received, ["latest"])
