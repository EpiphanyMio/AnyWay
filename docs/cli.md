# Windows CLI

Use `anyway-cli.exe` in the Windows installation directory (by default `%LOCALAPPDATA%\Programs\AnyWay`). Add that folder to PATH for the examples. From the Windows source tree install `requirements.txt` and substitute `python -m anyway.cli`. Hardware commands target Windows. Dry runs require no GUI, Qt or connected device.

```powershell
anyway-cli devices --json
anyway-cli set 48.8584 2.2945 --device android:SERIAL --duration 15
anyway-cli play route.json --device ios:UDID --speed 4.2 --seed 17 --passes 2 --json
anyway-cli play track.gpx --segment 2 --allow-return --ignore-metadata --dry-run --seed 17
anyway-cli stop --session SESSION_ID
anyway-cli clear --session SESSION_ID
anyway-cli clear --device android:SERIAL
```

- Copy the complete device ID from `devices`. With several devices, select one explicitly. A device lock serializes CLI writers. Do not use a separate GUI or another device controller for the same target during a test.
- `set` takes latitude and longitude, or `--file` pointing to an AnyWay JSON document or a single-point GPX segment. It holds the point for 30 seconds by default. Use `--duration 0 --keep` to request one write with no reset.
- `play` loads a [schema 1 file or GPX](configuration.md). GPX segment numbering starts at 1. Use `--allow-return` to accept a straight return leg and `--ignore-metadata` to accept coordinate-only import. Use `--seed` for repeatable random choices. A real device can change timing. Dry runs use a fixed virtual clock, capped at 100,000 samples. Add `--realtime` for interactive dry runs.
- In another terminal use the session ID in the foreground start event. `stop` stops writes and leaves the last simulated coordinate. `clear --session` stops writes and requests a reset, even with `--keep`. Add `--dry-run` when addressing a dry run. Neither command kills a process. They wait for acknowledgement after the final bridge operation. `clear --device` works when there is no active CLI writer.
- Normal completion, errors and Ctrl+C request a reset unless `--keep` was selected. A disconnect, OS cleanup, or a lost tunnel can change the result. Verify it in the target app. For a failed reset reconnect and run `clear --device KIND:ID`.
- `--timeout` is a cooperative deadline in seconds (3600 for play, 90 otherwise). Discovery and in-flight bridge operations have their own timeouts. Cleanup can extend past the deadline.

`--json` prints one JSON object per line to stdout with `formatVersion: 1` and an `event` field. Diagnostics go to stderr. Events include `devices`, `started`, `sample`, `finished`, `acknowledged`, `cleared` and `error`. Exit codes are 0 success, 2 input, 3 target or session, 4 bridge or timeout, 5 cleanup failure and 130 interrupted.

### Repeatable faults

```powershell
anyway-cli play route.json --dry-run --json --seed 42 --fault spike --fault-start 5 --fault-duration 2 --fault-count 3 --fault-offset 30
```

Choose `off`, `skip`, `freeze`, `spike` or `coarse`. The last mode uses `--fault-interval` (1–10 seconds). Enabled modes add write events with theoretical and attempted points, result and seed. See [fault timing and limits](faults.md).
