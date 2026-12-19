# Configuration and local state

AnyWay reads and writes JSON in UTF-8. The shared [fixtures](../tests/fixtures/schema1.json) cover a legacy document and all three presets. Run `python3 scripts/check_interop.py` with Swift installed to exercise both codecs and the iPhone editor.

| Storage | Contract |
| --- | --- |
| Exported file | `schemaVersion` 1, nonblank `name`, WGS-84 `point` and `route` (0–10,000 points), positive `speedMetersPerSecond`, `jitterPercent` (0–100), integer `passes` (1–1,000). Each coordinate has `latitude` then `longitude` in degrees. |
| Optional fields | Missing `pathVariationMeters` defaults to 2 (range 0–20), `dynamicSpeed` to false and `dynamicSpeedPlan` to the automatic standard profile. |
| Speed plan | `mode` is `automatic` or `custom`. Stable wire values `campus`, `easy`, `endurance` identify the three profiles. The remaining fields are `intervalKilometers`, `lowPaceSeconds` (seconds per km), and `recoverySeconds` (low-speed duration). Defaults are 0.8, 600, and 25. Unknown presets are errors. |
| macOS / iPhone | `lastRouteDraft.v1` stores a Codable draft, including editable numeric **strings**, optional `dynamicSpeedDraft`, pending text, points and tab index. iPhone `RouteOptions` restores both draft and file forms. `placeSearchHistory.v1` holds at most 12 queries. |
| Windows | `draft.json` stores editable text, numeric controls, points, `dynamicMode`, `dynamicPreset`, `interval`, `lowMinutes`, `lowSeconds`, `recovery` and editor mode. `settings.json` stores preferences and history. |
| Desktop devices | A shared draft persists. Per-device overrides belong to the current session and use the same editor fields. Returning to shared settings discards that override only. |

The map editor stores generated loop points. Device identifiers, pairing data, recent addresses, the selected interface and update preferences never enter a route export. The editor can contain fewer than two points. Playback requires a nonzero length.

## GPX 1.1

Use **Import JSON / GPX** on any host. The file must be UTF-8, at most 8 MiB and contain at most 10,000 coordinates in up to 256 nonempty tracks/segments or routes. A route is a single segment. Choose one segment per import. No line is drawn across a gap. Waypoint-only or mixed standalone waypoint documents, invalid coordinates, DTDs and entity declarations are rejected. A single point becomes a fixed position.

The confirmation panel identifies an open path. **Confirm return and import** authorizes a final straight leg back to its start for each playback pass. Cancel to leave the editor unchanged. Original point order is retained when exporting. AnyWay does not offer open-ended playback. GPX carries spatial coordinates only. Elevation, timestamps, styles, extensions and speed settings are not saved or used to drive playback. Use JSON for movement settings.

The HarmonyOS transport uses a separate encoder for testhelper. Its batch limit is 1,000 samples and integer intervals. The desktop editor still permits 10,000 points.
