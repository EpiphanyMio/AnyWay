"""One in-memory route, one LAN interface, one receiver, no file access."""
from __future__ import annotations

import hashlib
import ipaddress
import re
import secrets
import socket
import threading
import time

from .language import tr

LIMIT = 4 * 1024 * 1024
NETWORKS = tuple(ipaddress.ip_network(cidr) for cidr in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"))


def allowed(address):
    try:
        ip = ipaddress.IPv4Address(address)
        return any(ip in network for network in NETWORKS)
    except ValueError:
        return False


def interfaces():
    from PySide6.QtNetwork import QNetworkInterface
    flags = QNetworkInterface.InterfaceFlag
    for interface in QNetworkInterface.allInterfaces():
        if not interface.flags() & flags.IsUp or interface.flags() & (flags.IsLoopBack | flags.IsPointToPoint):
            continue
        for row in interface.addressEntries():
            address = row.ip().toString()
            if allowed(address) and row.prefixLength() > 0:
                yield interface.humanReadableName(), ipaddress.ip_interface(f"{address}/{row.prefixLength()}")


def _listen(address):
    for _ in range(24):
        server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        try:
            if hasattr(socket, "SO_EXCLUSIVEADDRUSE"):
                server.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
            server.bind((address, 0))
            if server.getsockname()[1] >= 49152:
                server.listen(4)
                server.settimeout(.15)
                return server
        except Exception:
            server.close()
            raise
        server.close()
    raise OSError(tr("传输失败，已停止分享。"))


class Snapshot:
    def __init__(self, interface, data: bytes, lifetime=120):
        if not 0 < len(data) <= LIMIT:
            raise ValueError(tr("分享配置最大 4 MiB。"))
        if not 0 < lifetime <= 120:
            raise ValueError("Invalid lifetime")
        host = str(interface.ip)
        if not allowed(host) or interface not in (i for _, i in interfaces()):
            raise ValueError(tr("请选择当前局域网的 IPv4 地址。"))
        self.network = interface.network
        self.data = bytes(data)
        self.hash = hashlib.sha256(self.data).hexdigest()
        self.token = secrets.token_hex(32)
        self.server = _listen(host)
        self.port = self.server.getsockname()[1]
        self.code = f"anyway:config:1:{host}:{self.port}:{len(data)}:{self.token}:{self.hash}"
        self.host = f"{host}:{self.port}"
        self.client = None
        self.attempts = 0
        self.delivered = False
        self.stop = threading.Event()
        self.status = "waiting"
        self.expires = time.monotonic() + lifetime
        self.thread = threading.Thread(target=self._serve, name="AnyWay route snapshot", daemon=True)
        try:
            self.thread.start()
        except Exception:
            self.server.close()
            raise

    def close(self):
        self.stop.set()
        self.thread.join()

    def _serve(self):
        outcome = "expired"
        try:
            while not self.stop.is_set() and time.monotonic() < self.expires:
                try:
                    peer, address = self.server.accept()
                except socket.timeout:
                    continue
                with peer:
                    if ipaddress.ip_address(address[0]) not in self.network:
                        continue
                    try:
                        result = self._handle(peer)
                        if result:
                            outcome = result
                            break
                    except (OSError, UnicodeError, ValueError):
                        if self.attempts >= 4 and not self.delivered:
                            outcome = "failed"
                            break
        except OSError:
            outcome = "failed"
        finally:
            self.server.close()
            self.data = b""
            self.status = "canceled" if self.stop.is_set() and outcome != "complete" else outcome

    def _handle(self, conn):
        conn.settimeout(.2)
        end = min(self.expires, time.monotonic() + 3)
        packet = bytearray()
        while not self.stop.is_set() and time.monotonic() < end and len(packet) < 4096:
            try:
                chunk = conn.recv(4096 - len(packet))
            except socket.timeout:
                continue
            if not chunk:
                return
            packet.extend(chunk)
            if b"\r\n\r\n" in packet:
                break
        if not packet.endswith(b"\r\n\r\n") or self.stop.is_set() or time.monotonic() >= self.expires:
            return
        request = packet.decode("ascii").split("\r\n")
        headers = {}
        for row in request[1:-2]:
            key, sep, value = row.partition(": ")
            if not sep or key.lower() in headers:
                return
            headers[key.lower()] = value
        receiver = headers.get("x-anyway-client", "")
        if (request[0] != f"GET /v1/config/{self.token} HTTP/1.1" or headers.get("host") != self.host
                or not re.fullmatch(r"[0-9a-f]{32}", receiver) or self.client not in (None, receiver)
                or set(headers) - {"host", "connection", "x-anyway-client", "x-anyway-ack"}):
            conn.sendall(b"HTTP/1.1 404 Not Found\r\nConnection: close\r\nContent-Length: 0\r\n\r\n")
            return
        if "x-anyway-ack" in headers:
            if not self.delivered or headers["x-anyway-ack"] != self.hash:
                return
            conn.sendall(b"HTTP/1.1 204 No Content\r\nConnection: close\r\nContent-Length: 0\r\n\r\n")
            return "complete"
        if self.attempts >= 4:
            return "failed"
        self.client = receiver
        self.attempts += 1
        header = ("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nCache-Control: no-store\r\n"
                  f"Content-Length: {len(self.data)}\r\nConnection: close\r\n\r\n")
        conn.sendall(header.encode("ascii"))
        remaining = memoryview(self.data)
        while remaining and not self.stop.is_set() and time.monotonic() < self.expires:
            try:
                written = conn.send(remaining[:32768])
            except socket.timeout:
                continue
            if not written:
                return
            remaining = remaining[written:]
        if not remaining:
            self.delivered = True
