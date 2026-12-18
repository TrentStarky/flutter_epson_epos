## 0.1.0

- **Breaking:** requires Flutter 3.44+ / Dart 3.12+. Android migrated to AGP 9 built-in Kotlin.
- iOS: rewritten in Swift on ePOS2 iOS SDK 2.27.0 (xcframework, arm64 simulator support).
  Discovery, printing, cancel and printer settings now work. Adds a privacy manifest.
- Android: native libs re-synced to ePOS2 2.35.0 for all ABIs (the jar and the arm `.so` files
  were from different releases). Removed unused EasySelect and the `armeabi` ABI.
- `onDiscovery()` default type `ALL` now works (it threw `MissingPluginException`). New `timeout`
  parameter. `onCancelDiscovery()` completes a pending discovery right away. Failures throw
  `PlatformException`.
- `onPrint` waits for the printer to confirm the job, so `success` means printed, and paper-out or
  cover-open are reported. Jobs are serialised and each connection is closed afterwards.
- `getPrinterSetting` / `setPrinterSetting` now return results (they never completed before), and
  paper width is no longer forced to 80mm.
- Android: adds `BLUETOOTH_SCAN`/`BLUETOOTH_CONNECT`, drops the storage permissions, and turns off
  SDK file logging in release builds.
- Adds printer series: TM-m50II, TM-m55, TM-P20II, TM-P80II, TM-T88VII, TM-U220II, TM-L100.

## 0.0.2

- [Addroid] added USB Print. Special thanks @brasizza
## 0.0.1+7

- [Addroid] Added: Get error messages via Printer Status

## 0.0.1+6

- [Addroid] Added: setPrinterSetting
- [Addroid] Fixed: Disconnect Printer

## 0.0.1+5

- [Addroid] Fixed: Clear commands
## 0.0.1+4

- [Addroid] Fixed: Cannot connect when printing multiple times.
## 0.0.1+3

- Add commands: addLineSpace, addFeedLine, addCut, addTextAlign
## 0.0.1+2

- Typo
## 0.0.1+1

- Initial release.
