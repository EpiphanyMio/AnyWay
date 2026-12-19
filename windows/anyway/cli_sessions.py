"""Per-user foreground CLI sessions. The kernel releases the device lock on exit."""
from __future__ import annotations

from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path
import re
import secrets
import time

from .user_data import APP_DIR


class SessionError(RuntimeError):
    pass


def directory() -> Path:
    root = Path(os.getenv("LOCALAPPDATA") or APP_DIR.parent) / "AnyWay" / "cli-sessions"
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    return root


@contextmanager
def device_lock(device: str):
    key = hashlib.sha256(device.encode()).hexdigest()
    path = directory() / (key + ".lock")
    with path.open("a+b") as stream:
        if stream.tell() == 0:
            stream.write(b"\0")
            stream.flush()
        stream.seek(0)
        try:
            if os.name == "nt":
                import msvcrt
                msvcrt.locking(stream.fileno(), msvcrt.LK_NBLCK, 1)
            else:
                import fcntl
                fcntl.flock(stream, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError as exc:
            raise SessionError("Device busy. Use stop or clear --session with the active CLI session ID.") from exc
        # A process killed without __exit__ leaves a stale discovery file.
        # We hold its kernel lock, so no previous writer can still be running.
        active = path.with_suffix(".json")
        if active.exists():
            try:
                abandoned = _read(active).get("id", "")
                if isinstance(abandoned, str) and re.fullmatch(r"[a-f0-9]{32}", abandoned):
                    _unlink(path.parent / (abandoned + ".request"))
            except (OSError, ValueError, AttributeError):
                pass
            _unlink(active)
        yield key


def _unlink(path):
    # Windows can briefly deny delete access while another process reads.
    for attempt in range(6):
        try:
            path.unlink(missing_ok=True)
            return
        except PermissionError:
            if attempt == 5:
                raise
            time.sleep(.01)


def _write(path: Path, value: dict):
    tmp = path.with_suffix(".writing-" + secrets.token_hex(8))
    try:
        with tmp.open("x", encoding="utf-8") as f:
            json.dump(value, f)
        os.replace(tmp, path)
    finally:
        tmp.unlink(missing_ok=True)


def _read(path: Path):
    with path.open("rb") as src:
        return json.loads(src.read(2048))


class Session:
    def __init__(self, key: str, dry_run: bool):
        self.id = secrets.token_hex(16)
        self.active = directory() / (key + ".json")
        self.mailbox = directory() / (self.id + ".request")
        self.answer = directory() / (self.id + ".result")
        self.dry_run = dry_run
        self.command = None

    def __enter__(self):
        _write(self.active, {"id": self.id, "pid": os.getpid(), "dryRun": self.dry_run})
        return self

    def poll(self):
        if self.command is None and self.mailbox.exists():
            # An empty request may briefly exist between exclusive create and close.
            try:
                message = _read(self.mailbox)
            except (ValueError, PermissionError, FileNotFoundError):
                return None
            if isinstance(message, dict) and message.get("id") == self.id and message.get("command") in ("stop", "clear"):
                self.command = message["command"]
        return self.command

    def __exit__(self, _, error, tb):
        # Acknowledge only after the last bridge operation, including cleanup.
        try:
            if self.command:
                _write(self.answer, {"id": self.id, "command": self.command, "ok": error is None,
                                     "detail": str(error) if error else ""})
        finally:
            _unlink(self.active)
            _unlink(self.mailbox)


def request(session_id: str, command: str, timeout: float, dry_run: bool):
    if not re.fullmatch(r"[a-f0-9]{32}", session_id) or command not in ("stop", "clear"):
        raise SessionError("Invalid session ID or command.")
    root = directory()
    for active in root.glob("*.json"):
        try:
            record = _read(active)
        except (ValueError, OSError):
            continue
        if isinstance(record, dict) and record.get("id") == session_id and record.get("dryRun") is dry_run:
            break
    else:
        raise SessionError("No matching foreground session. Check the ID and --dry-run.")
    mailbox = root / (session_id + ".request")
    answer = root / (session_id + ".result")
    try:
        with mailbox.open("x", encoding="utf-8") as f:
            json.dump({"id": session_id, "command": command}, f)
    except FileExistsError as exc:
        raise SessionError("Another request is pending for this session.") from exc
    deadline = time.monotonic() + timeout
    try:
        while True:
            if answer.exists():
                reply = _read(answer)
                if (reply.get("id"), reply.get("command"), reply.get("ok")) != (session_id, command, True):
                    raise SessionError(reply.get("detail") or "Control operation failed.")
                return
            if time.monotonic() >= deadline:
                raise TimeoutError("Control timed out. Check the foreground process and actual location before retrying.")
            if not active.exists() and not answer.exists():
                raise SessionError("The foreground session ended before acknowledging the command.")
            time.sleep(.05)
    finally:
        _unlink(mailbox)
        _unlink(answer)
