# AnyWay

Test location-aware apps on devices you control. Set a point, build a repeatable route and compare how different devices respond. [中文指南](README.zh-CN.md) · [Configuration](docs/configuration.md) · [iPhone setup](docs/ios.md)

## Choose a host

| Host | Targets | Requirements |
| --- | --- | --- |
| [macOS](mac/README.md) | Physical iPhone over USB or Wi-Fi, Android, iOS Simulator | Apple Silicon package, macOS 13+. Simulator control requires Xcode. |
| [Windows](windows/README.md) | Physical iPhone over USB or Wi-Fi, Android, HarmonyOS 7+ | Windows 10/11 x64. Use the driver check if USB discovery fails. HarmonyOS needs hdc and testhelper. |
| [iPhone](docs/ios.md) | The same phone only | The device build checks for iOS 27+. The unsigned IPA needs compatible signing, pairing and a tunnel. |

Prebuilt desktop installers can control supported physical iPhones without installing Xcode. Trust the computer over USB first, enable Developer Mode when prompted, then optionally pair for Wi-Fi. Android targets need USB debugging and the matching mock location companion. Device support varies by OS, permissions and installed tools.

## A first test

1. Connect a test device. Search for a place, click the map or enter `48.8584, 2.2945` in WGS-84 latitude, longitude order. Coordinate parsing works offline.
2. Set the point or add it to a route. Add a second point. Choose a side and perimeter to generate a closed loop. A 400 m loop needs a straight shorter than 200 m.
3. Set speed in m/s or time per kilometre, repetitions and optional motion variation. Start playback and check the receiving app.
4. **Stop** leaves the last simulated location in place. **Clear location** requests normal positioning. Reconnect and retry if a device was disconnected.

Save a [schema 1 JSON](docs/configuration.md) file to share coordinates and movement settings across all three clients. Local test results describe what AnyWay submitted. Verify behaviour separately in the target app.

## Build from source

Run `python3 scripts/check_versions.py`. Use `swift test` in `mac/` and `python -m unittest discover -s tests -v` in `windows/`. On a Mac, `python3 scripts/check_interop.py` checks Python, Swift and iPhone editor compatibility.

The Apple builds require Xcode. Use `bash mac/scripts/build-app.sh`, `bash mac/scripts/build-pkg.sh` or `bash ios/scripts/build.sh device`. On Windows run `powershell -File windows\scripts\build.ps1`. The root `VERSION` governs both desktops, both Android companions and iPhone. Unchanged packages may retain an earlier internal version and filename after verification.

## Desktop workbench

Import JSON or GPX, generate loops, plan A/B playback, and export local geofence reference events. Read the [configuration](docs/configuration.md), [playback](docs/playback.md), [geofence](docs/geofences.md), and [fault injection](docs/faults.md) guides. The [Windows CLI](docs/cli.md) supports a virtual device for automated tests. The [iPhone LAN import](docs/local-transfer.md) receives a route snapshot from either desktop.

## Support

Use the issue template for a reproducible problem. Include the host, target and connection, with private fields removed. [Contributing](CONTRIBUTING.md) · [Privacy](docs/privacy.md) · [Other test workflows](docs/alternatives.md) · [Third-party licenses](THIRD_PARTY.md)
