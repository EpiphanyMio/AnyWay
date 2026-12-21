# Choosing a location test tool

Documentation checked on December 21, 2026.

| Tool | Documented workflow |
| --- | --- |
| Xcode | Simulate locations in tests in Apple's development environment. [Apple documentation](https://developer.apple.com/documentation/xcode/simulating-location-in-tests) |
| Android Emulator | Use the emulator's Extended Controls for location and route playback. Use the emulator console to send fixes from a script. [Extended Controls](https://developer.android.com/studio/run/emulator-extended-controls#location) · [Console commands](https://developer.android.com/studio/run/emulator-console#geo) |
| AnyWay | Use a desktop host with a connected test device, or the separately provisioned iPhone app on its own device. See the README for platform requirements and feature availability. |
