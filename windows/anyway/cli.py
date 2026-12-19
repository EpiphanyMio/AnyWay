"""Windows device automation. No Qt imports or GUI event loop."""
from __future__ import annotations

import argparse
from dataclasses import asdict, replace
import json
import math
from pathlib import Path
import secrets
import signal
import sys
import threading
import time

from . import cli_sessions, gpx
from .faults import FaultPlan, MODES
from .core import Configuration, Coordinate, LiveRoute, route_length

FORMAT = 1


class CleanupError(RuntimeError):
    pass


class ArgumentParser(argparse.ArgumentParser):
    def error(self, message):
        raise ValueError(message)


def parser():
    root = ArgumentParser(prog="anyway-cli", description=__doc__, allow_abbrev=False)
    operations = root.add_subparsers(dest="command", required=True)
    for cmd in ("devices", "set", "play", "stop", "clear"):
        p = operations.add_parser(cmd, allow_abbrev=False)
        p.add_argument("--json", action="store_true", help="write versioned JSON Lines")
        p.add_argument("--dry-run", action="store_true", help="use a virtual device")
        p.add_argument("--timeout", type=float, default=3600 if cmd == "play" else 90,
                       help="cooperative deadline in seconds")
        if cmd in ("set", "play", "clear"):
            p.add_argument("--device", metavar="KIND:ID")
        if cmd in ("stop", "clear"):
            p.add_argument("--session", required=cmd == "stop")
        if cmd in ("set", "play"):
            p.add_argument("--keep", action="store_true", help="end without requesting a location reset")
            p.add_argument("--realtime", action="store_true", help="honour the clock in dry-run mode")
            p.add_argument("--segment", type=int, help="1-based GPX segment index")
            p.add_argument("--ignore-metadata", action="store_true", help="read only coordinates from GPX")
        if cmd == "set":
            p.add_argument("coordinates", nargs="*", type=float, metavar="COORD")
            p.add_argument("--file", type=Path)
            p.add_argument("--duration", type=float, default=30)
        if cmd == "play":
            p.add_argument("file", type=Path)
            p.add_argument("--speed", type=float, help="metres per second")
            p.add_argument("--passes", type=int)
            p.add_argument("--seed", type=int)
            p.add_argument("--fault", choices=tuple(MODES), default="off")
            p.add_argument("--fault-start", type=float, default=5)
            p.add_argument("--fault-duration", type=float, default=3)
            p.add_argument("--fault-count", type=int, default=1)
            p.add_argument("--fault-offset", type=float, default=30)
            p.add_argument("--fault-interval", type=float, default=3)
            p.add_argument("--allow-return", action="store_true", help="allow the return leg for an open GPX")
    return root


class Output:
    def __init__(self, machine, stream):
        self.machine, self.stream = machine, stream

    def __call__(self, event, **data):
        if self.machine:
            line = json.dumps({"formatVersion": FORMAT, "event": event, **data}, allow_nan=False)
        else:
            line = event + " " + " ".join(f"{k}={v}" for k, v in data.items())
        print(line, file=self.stream, flush=True)


class Bridges:
    def inventory(self):
        if sys.platform != "win32":
            raise RuntimeError("Hardware commands require Windows. Use --dry-run for a local simulation.")
        from . import android, harmony, ios
        devices = []
        for name, module in (("ios", ios), ("android", android), ("harmony", harmony)):
            try:
                devices.extend(f"{name}:{item}" for item in module.connected_devices())
            except (OSError, RuntimeError, ValueError) as exc:
                print(f"{name}: {exc}", file=sys.stderr)
        return devices

    def connect(self, kind):
        from . import android, harmony, ios
        return {"ios": ios.PhoneSession, "android": android.AndroidBridge, "harmony": harmony.HarmonyBridge}[kind]()


class VirtualDevice:
    def set(self, serial, point):
        pass

    def clear(self, serial):
        pass


def load(options):
    if options.command == "set":
        if options.file and options.coordinates:
            raise ValueError("Choose a coordinate pair or --file.")
        if not options.file:
            if len(options.coordinates) != 2 or options.segment is not None:
                raise ValueError("Expected latitude longitude, or --file PATH.")
            return Configuration(point=Coordinate(*options.coordinates))
    data = gpx.read_file(options.file)
    ext = options.file.suffix.lower()
    if ext == ".json":
        if options.segment is not None:
            raise ValueError("--segment applies to GPX only.")
        config = Configuration.from_json(data.decode("utf-8-sig"))
    elif ext == ".gpx":
        doc = gpx.decode(data)
        if len(doc.segments) > 1 and options.segment is None:
            raise ValueError("Select one GPX segment with --segment N.")
        if doc.has_metadata and not getattr(options, "ignore_metadata", False):
            raise ValueError("GPX timestamps, elevation and extra metadata are ignored. Pass --ignore-metadata to confirm.")
        index = 0 if options.segment is None else options.segment - 1
        points = doc.selected(index, allow_return=getattr(options, "allow_return", False))
        if options.command == "set" and len(points) != 1:
            raise ValueError("set needs a single GPX point. Use play for routes.")
        config = Configuration(point=points[0], route=points, passes=1)
    else:
        raise ValueError("Expected a .json or .gpx file.")
    if options.command == "play":
        if options.speed is not None:
            config = replace(config, speedMetersPerSecond=options.speed)
        if options.passes is not None:
            config = replace(config, passes=options.passes)
        if len(config.route) < 2 or route_length(config.route) < .001:
            raise ValueError("Playback requires two distinct points.")
    config.validate()
    return config


def select(devices, explicit):
    if explicit is not None:
        if explicit not in devices:
            raise cli_sessions.SessionError("Unknown device. Run devices and use the complete KIND:ID.")
        return explicit
    if len(devices) != 1:
        raise cli_sessions.SessionError("Expected exactly one device. Run devices and specify --device KIND:ID.")
    return devices[0]


def run_foreground(options, device, bridge, config, session, emit, cancel, deadline):
    kind, serial = device.split(":", 1)
    is_route = options.command == "play"
    seed = options.seed if is_route and options.seed is not None else secrets.randbits(63)
    plan = FaultPlan()
    if is_route and options.fault != "off":
        if options.seed is None:
            seed = secrets.randbits(32)
        plan = FaultPlan(options.fault, seed, options.fault_start, options.fault_duration,
                         options.fault_count, options.fault_offset, options.fault_interval)
        plan.check_backend(kind)
    route = LiveRoute(config, seed, 0, 1) if is_route else None
    point = route.point if route else config.point
    tick = 1.0 if kind == "harmony" else .5
    instant = options.dry_run and not options.realtime
    emit("started", session=session.id, device=device, dryRun=options.dry_run, seed=seed if route else None)
    wrote = False
    keep = options.keep
    reason = "completed"
    try:
        last = time.monotonic()
        elapsed = 0.0
        sent = 0
        while True:
            command = session.poll()
            if command:
                reason = "stopped" if command == "stop" else "cleared"
                keep = command == "stop"
                break
            if cancel.is_set():
                raise KeyboardInterrupt
            now = time.monotonic()
            if now >= deadline:
                raise TimeoutError("Playback deadline exceeded.")
            previous = elapsed
            if sent:
                if not instant and now - last < tick:
                    cancel.wait(min(.05, tick - (now - last)))
                    continue
                step = tick if instant else now - last
                elapsed += step
                if route is None and elapsed >= options.duration:
                    break
                if route and not route.finished:
                    delta = plan.step(previous, elapsed)
                    if delta > 0:
                        point = route.advance(delta)
            decision = plan.decide(point, previous, elapsed, seed, bool(route and route.finished))
            if (route or not sent) and decision.attempted is not None:
                wrote = True
                try:
                    bridge.set(serial, decision.attempted)
                except Exception:
                    if plan.mode != "off":
                        emit("write", device=device, **decision.record(seed, "failed"))
                    raise
                if plan.mode != "off":
                    emit("write", device=device, **decision.record(seed, "sent"))
                emit("sample", device=device, elapsed=elapsed, **asdict(decision.attempted))
                if sent == 0:
                    now = time.monotonic()
            elif decision.attempted is None:
                emit("write", device=device, **decision.record(seed, "skipped"))
            sent += 1
            last = now
            if route and route.finished and decision.attempted is not None or not route and (instant or options.duration == 0):
                break
            if instant and sent > 100_000:
                raise ValueError("Dry run exceeds 100000 samples. Reduce repetitions or increase speed.")
    finally:
        if wrote or reason == "cleared":
            try:
                if not keep:
                    bridge.clear(serial)
                elif hasattr(bridge, "detach"):
                    bridge.detach()
            except Exception as exc:
                raise CleanupError(f"Reconnect {device}, verify its location and run anyway-cli clear --device {device}. {exc}") from exc
        emit("finished", session=session.id, reason=reason if sys.exc_info()[0] is None else "interrupted",
             location=("retained" if keep else "cleared") if wrote or reason == "cleared" else "unchanged")


def execute(options, emit, provider, cancel):
    if getattr(options, "realtime", False) and not options.dry_run:
        raise ValueError("--realtime applies only to --dry-run.")
    if not math.isfinite(options.timeout) or options.timeout <= 0:
        raise ValueError("Timeout must be positive and finite.")
    if options.command == "set" and (not math.isfinite(options.duration) or options.duration < 0):
        raise ValueError("Duration must be nonnegative and finite.")
    deadline = time.monotonic() + options.timeout
    if getattr(options, "session", None) is not None:
        if getattr(options, "device", None):
            raise ValueError("Choose a session or a device.")
        cli_sessions.request(options.session, options.command, options.timeout, options.dry_run)
        emit("acknowledged", command=options.command, session=options.session, dryRun=options.dry_run)
        return
    config = load(options) if options.command in ("set", "play") else None
    devices = ["virtual:local"] if options.dry_run else provider.inventory()
    if time.monotonic() >= deadline:
        raise TimeoutError("Discovery deadline exceeded.")
    if options.command == "devices":
        emit("devices", devices=devices, dryRun=options.dry_run)
        return
    device = select(devices, options.device)
    kind, serial = device.split(":", 1)
    with cli_sessions.device_lock(device) as key:
        bridge = VirtualDevice() if options.dry_run else provider.connect(kind)
        if options.command == "clear":
            try:
                bridge.clear(serial)
            except Exception as exc:
                raise CleanupError(f"Clear failed for {device}. Reconnect and retry. {exc}") from exc
            emit("cleared", device=device, dryRun=options.dry_run)
            return
        with cli_sessions.Session(key, options.dry_run) as session:
            run_foreground(options, device, bridge, config, session, emit, cancel, deadline)


def main(argv=None, *, provider=None, stream=None, cancel=None):
    args = list(sys.argv[1:] if argv is None else argv)
    emit = Output("--json" in args, stream or sys.stdout)
    cancel = cancel or threading.Event()
    old_handler = None
    try:
        if "--json" in args and any(a in ("--help", "-h") for a in args):
            emit("help", text=parser().format_help())
            return 0
        if args and args[0] == "--json":
            args = args[1:] + ["--json"]
        options = parser().parse_args(args)
        if threading.current_thread() is threading.main_thread():
            old_handler = signal.signal(signal.SIGINT, lambda *_: cancel.set())
        execute(options, emit, provider or Bridges(), cancel)
        return 0
    except KeyboardInterrupt:
        code, message = 130, "Interrupted"
    except CleanupError as exc:
        code, message = 5, str(exc)
    except cli_sessions.SessionError as exc:
        code, message = 3, str(exc)
    except (ValueError, KeyError, TypeError, AttributeError, OverflowError, FileNotFoundError) as exc:
        code, message = 2, str(exc)
    except Exception as exc:
        code, message = 4, str(exc)
    finally:
        if old_handler is not None:
            signal.signal(signal.SIGINT, old_handler)
    print(message, file=sys.stderr)
    emit("error", code=code, message=message)
    return code


if __name__ == "__main__":
    raise SystemExit(main())
