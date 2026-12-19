import hashlib
import ipaddress
import json
import socket
import time
import unittest
from unittest.mock import patch

from anyway import lan_share
from anyway.core import Configuration


class TransferTests(unittest.TestCase):
    def setUp(self):
        self.data = Configuration().to_json().encode("utf-8")
        self.interface = ipaddress.ip_interface("127.0.0.1/8")
        self.nonce = "45" * 16

    def serve(self, lifetime=2):
        with patch.object(lan_share, "allowed", return_value=True), \
             patch.object(lan_share, "interfaces", return_value=[("test", self.interface)]):
            self.server = lan_share.Snapshot(self.interface, self.data, lifetime)
        self.addCleanup(self.server.close)

    def request(self, *, token=None, client=None, ack=None, method="GET"):
        s = self.server
        message = (f"{method} /v1/config/{token or s.token} HTTP/1.1\r\nHost: {s.host}\r\n"
                   f"X-AnyWay-Client: {client or self.nonce}\r\n")
        if ack:
            message += f"X-AnyWay-Ack: {ack}\r\n"
        with socket.create_connection(("127.0.0.1", s.port), timeout=2) as sock:
            sock.sendall((message + "Connection: close\r\n\r\n").encode("ascii"))
            return sock.makefile("rb").read()

    def closed(self, expected):
        self.server.thread.join(3)
        self.assertFalse(self.server.thread.is_alive())
        self.assertEqual(self.server.status, expected)
        self.assertFalse(self.server.data)
        with self.assertRaises(OSError):
            socket.create_connection(("127.0.0.1", self.server.port), timeout=.3)

    def test_one_receiver_retries_then_ack(self):
        self.serve()
        self.assertNotIn("name", self.server.code)
        self.assertEqual(self.server.code.split(":")[5], str(len(self.data)))
        self.assertEqual(self.server.hash, hashlib.sha256(self.data).hexdigest())
        self.assertIn(b"404", self.request(token="ab" * 32))
        self.assertIn(b"404", self.request(method="POST"))
        self.assertFalse(self.request(ack=self.server.hash))
        self.assertTrue(self.request().endswith(self.data))
        self.assertIn(b"404", self.request(client="ab" * 16))
        self.assertTrue(self.request().endswith(self.data))
        self.assertFalse(self.request(ack="wrong"))
        self.assertIn(b"204", self.request(ack=self.server.hash))
        self.closed("complete")

    def test_expiry_cancellation_and_budget_exhaustion(self):
        self.serve(.2)
        self.closed("expired")
        self.serve()
        with socket.create_connection(("127.0.0.1", self.server.port), timeout=2) as sock:
            sock.sendall(b"GET /")
            time.sleep(.02)
            self.server.close()
        self.closed("canceled")
        self.serve()
        for _ in range(4):
            self.assertIn(self.data, self.request())
        self.assertFalse(self.request())
        self.closed("failed")

    def test_fails_closed(self):
        for ip in ["127.0.0.1", "0.0.0.0", "169.254.1.1", "192.0.2.1", "172.32.0.1", "localhost", "::1"]:
            self.assertFalse(lan_share.allowed(ip))
        for ip in ["10.0.0.1", "172.16.0.2", "172.31.2.3", "192.168.1.1"]:
            self.assertTrue(lan_share.allowed(ip))
        with self.assertRaises(ValueError):
            lan_share.Snapshot(self.interface, self.data)
        with self.assertRaises(ValueError):
            lan_share.Snapshot(self.interface, b"x" * (lan_share.LIMIT + 1))

    def test_types_are_not_coerced(self):
        for changes in ({"schemaVersion": True}, {"route": {}}, {"point": {"latitude": True, "longitude": 0}},
                        {"dynamicSpeed": 1}, {"dynamicSpeedPlan": {"lowPaceSeconds": "12"}},
                        {"speedMetersPerSecond": True}, {"passes": False}, {"jitterPercent": float("nan")}):
            with self.assertRaises(ValueError):
                Configuration.from_json(json.dumps({**json.loads(self.data), **changes}))
