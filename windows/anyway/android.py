"""Android physical-device mock location through ADB and the companion app."""
from __future__ import annotations

from .language import tr

import re
import shutil
import subprocess
import threading
import time

from .core import Coordinate

PACKAGE = "com.anyway.windows.mock"
RECEIVER = PACKAGE + "/.LocationCommandReceiver"
ACTION = PACKAGE + ".LOCATION_COMMAND"
SERVICE = PACKAGE + "/.MockLocationService"
_RESULT = re.compile(r"Broadcast completed: result=(-?\d+)")


def _adb() -> str:
    executable = shutil.which("adb")
    if not executable:
        raise RuntimeError(tr("未找到 adb。请安装 Android SDK Platform-Tools 并加入 PATH。"))
    return executable


def connected_devices() -> list[str]:
    try:
        result = subprocess.run([_adb(), "devices", "-l"], capture_output=True, text=True,
                                timeout=15, check=True, encoding="utf-8", errors="replace",
                                creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
    except subprocess.TimeoutExpired as exc:
        raise RuntimeError(tr("ADB 设备查询超时。")) from exc
    except subprocess.CalledProcessError as exc:
        raise RuntimeError(tr("ADB 设备查询失败：") + (exc.stderr or "").strip()) from exc
    devices = []
    for line in result.stdout.splitlines()[1:]:
        parts = line.split()
        if len(parts) >= 2 and parts[1] == "device":
            devices.append(parts[0])
    return devices


class AndroidBridge:
    def __init__(self):
        self._active: set[str] = set()
        self._lock = threading.RLock()

    def _run(self, serial: str, args: list[str], *, timeout: float = 20):
        try:
            return subprocess.run([_adb(), "-s", serial, "shell", *args],
                                  capture_output=True, text=True, timeout=timeout,
                                  encoding="utf-8", errors="replace",
                                  creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
        except subprocess.TimeoutExpired as exc:
            raise RuntimeError(tr("Android 定位命令超时；请检查 USB 连接。")) from exc

    def _broadcast(self, serial: str, command: str, point: Coordinate | None, *, timeout: float):
        args = ["am", "broadcast", "--receiver-foreground", "--receiver-include-background",
                "-n", RECEIVER, "-a", ACTION, "--es", "command", command]
        if point is not None:
            args += ["--es", "latitude", f"{point.latitude:.8f}",
                     "--es", "longitude", f"{point.longitude:.8f}"]
        result = self._run(serial, args, timeout=timeout)
        output = result.stdout + "\n" + result.stderr
        match = _RESULT.search(output)
        if result.returncode != 0 or match is None or match.group(1) != "200":
            detail = output.strip() or tr("ADB 退出码 {0}", result.returncode)
            raise RuntimeError(tr("Android 定位失败。请安装并打开配套 App，在开发者选项中将其设为模拟位置信息应用。") + ("\n" + detail.strip() if detail else ""))
    def _send(self, serial: str, command: str, point: Coordinate | None = None, *, timeout: float = 20):
        authority = PACKAGE + ".commands"
        args = ["content", "call", "--uri", "content://" + authority, "--method", command]
        if point is not None:
            args += ["--extra", f"latitude:s:{point.latitude:.8f}",
                     "--extra", f"longitude:s:{point.longitude:.8f}"]
        result = self._run(serial, args, timeout=timeout)
        output = result.stdout + "\n" + result.stderr
        if f"Could not find provider: {authority}" in output:
            self._broadcast(serial, command, point, timeout=timeout)
            return
        if "Bundle[{code=409}]" in output:
            result = self._run(serial, ["am", "start-foreground-service", "-n", SERVICE])
            if result.returncode != 0:
                raise RuntimeError(tr("Android 定位失败。\n") + (result.stderr or result.stdout).strip())
            for _ in range(15):
                time.sleep(0.2)
                result = self._run(serial, args, timeout=timeout)
                output = result.stdout + "\n" + result.stderr
                if "Bundle[{code=409}]" not in output:
                    break
        if result.returncode == 0 and "Bundle[{code=200}]" in output:
            return
        if "Bundle[{code=409}]" in output:
            raise RuntimeError(tr("Android 定位失败。模拟定位服务未就绪，请检查手机上的配套 App。"))
        detail = re.search(r"error=(.*?)\}\]", output)
        raise RuntimeError(tr("Android 定位失败。\n") + (detail.group(1) if detail else output.strip()))

    def set(self, serial: str, point: Coordinate):
        self._send(serial, "set", point)
        with self._lock:
            self._active.add(serial)

    def set_keep_awake(self, serial: str, enabled: bool):
        self._send(serial, "keep-awake" if enabled else "allow-sleep", timeout=4)

    def clear(self, serial: str):
        self._send(serial, "clear")
        with self._lock:
            self._active.discard(serial)

    def close(self):
        with self._lock:
            active = list(self._active)
        for serial in active:
            try:
                self.clear(serial)
            except RuntimeError:
                pass
