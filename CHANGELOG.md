## 0.2.0

- **Breaking: the 0.1 API is removed.** `EpsonEPOS` (`onDiscovery`, `onCancelDiscovery`,
  `onPrint`, `get`/`setPrinterSetting`) and its JSON replies, `EpsonPrinterModel`,
  `EpsonPrinterResponse`, `EpsonEPOSCommand`, the `EpsonEPOS*` enums, `EpsonEPOSHelper` and
  `epsonSeries` are gone, as is the native `epson_epos` method channel. The README's "Migrating
  from 0.1" section maps each call to its replacement.
- **New typed API:** `EpsonEpos` (discovery, Bluetooth pairing on iOS, SDK version and logging),
  `EpsonPrinter` (connect once, print many jobs) and `EpsonPrintCommand` (every print command,
  named after the SDK's `add*` methods, with typed values). Calls throw `PlatformException` with
  the SDK's error or callback code. Platform calls are generated with
  Pigeon, and constants cross by SDK name (37 of them differ in value between Android and iOS).
- **Print commands:** barcodes, 2D codes (QR, PDF417, DataMatrix, ...), logos, image options,
  ruled lines, page mode, rotation, label layout, full cuts, drawer pulse, buzzer, text language
  and rotation, and the printer language (`lang:`, for CJK/Thai/Vietnamese models).
- **Status and events:** `status()`, `startMonitor` / `events` (paper, cover, drawer, battery,
  connection), network status, print job status, transactions.
- **Printer management:** printer information, maintenance counters, settings and settings-Ex
  (JSON, with password), force recover/reset/pulse/stop-sound/command, admin and location.
- **Other devices:** customer displays (`EpsonLineDisplay` + `EpsonDisplayCommand`), barcode
  scanners, card readers, cash changers, payment terminals (CAT), hybrid printers (slip, MICR)
  and liner-free label printers.
- ePOS2 SDK **2.39.0** on both platforms. Android: jar and all four ABIs. iOS: Epson's new
  **dynamic** `libepos2.xcframework` (embedded in the app, with Epson's privacy manifest) replaces
  the static one; the copied `ePOS2.h` is gone and Swift imports the `libepos2` module. Adds the
  TM-U220II, SB-M30 and SB-H50 series on iOS.
- iOS: **Swift Package Manager** support (`ios/epson_epos/Package.swift`, with the SDK as a binary
  target). CocoaPods still works. The Swift sources moved to `ios/epson_epos/Sources/epson_epos/`.
  The example app now uses SPM only.
- CAT: `checkCard` reads a card without charging it (SDK 2.39+); the SDK's extended daily-log
  callback also completes `accessDailyLog`.
- Android: `LFCPrinter` admin/location return null (Epson's library lacks them; calling them
  crashed).
- Fixes: R8 keep rules ship with the plugin; disconnect retries while the SDK is busy; a
  missing printer series is an error instead of printing as TM-m10; iOS no longer blocks a thread
  waiting for SDK callbacks; discovery reports BLE addresses and takes filter options.
- **SDK mapping audit** (every call checked against the 2.39 API and manuals):
  - iOS: commands with null arguments (e.g. `addTextStyle(bold: true)`) failed with ERR_PARAM,
    because Flutter sends nulls as `NSNull`. Now they're treated as omitted.
  - Barcode and 2D-code sizes default to the printer's own setting, and layout values to 0,
    instead of values the SDK rejected. `addLayout` requires `width`; `addSymbol` takes
    `aztecLevelPercent`; `addLogo` takes an optional second key (TM-U220/U330 only; other models
    reject a missing key2 with ERR_PARAM).
  - Line display: omitted text position/colour mean "unused", as the SDK expects; symbol, image and
    marquee arguments follow the SDK's ranges; `registerDownloadImage` must be sent on its own and
    may take up to 5 minutes.
  - Status events: printer power-off was reported as a disconnect (status and connection events
    shared a code). On iOS the misspelled `EVENT_REMOVAL_DETECT_UNKOWN` now maps correctly.
  - CAT: no time limit by default (the SDK's own default); a result that arrives after its call
    ended comes as `EpsonCatLateResult`; `amount` defaults to total minus tax.
  - Cash changer: the drawer-open event is mapped (`EpsonCashDrawerOpened`).
  - Hybrid: `cancelInsertion` returns its own result, and ends a pending `waitInsertion`,
    `readMicr` or `cleanMicrReader` with CODE_CANCELED.
  - LFC: transactions and force calls (unsupported by the SDK for LFC) throw UNSUPPORTED.
  - Settings-Ex and `verifyPassword` use the SDK's current `SecureOption` calls (the old ones are
    obsolete) and take `password` / `verifyCertificate`.
  - New `bufferDuringReconnect` connect option (SDK `setBufferingEnabled`) on every device.
  - Discovery: `includeBondedDevices` replaces `bondedDevicesOnly` (it never filtered to paired
    devices; it adds them); `epsonNameFilter: null` keeps the SDK default. iOS Bluetooth unpairing
    keeps the `BT:` prefix.
  - Android: a Bluetooth search without the Bluetooth permissions throws PERMISSION_DENIED
    (it used to find nothing, silently).
  - iOS: `pairBluetooth` / `unpairBluetooth` ran Epson's Bluetooth calls on the main thread, which
    the manual forbids; `pairBluetooth` hung the app. They now run on a background thread.
- **API documentation:** every public class, method, field and enum value is documented (enum
  docs are generated with the constants), and the `public_member_api_docs` lint keeps it that way.
  `EpsonDisplayCommand.rawData` is now `command`, matching the other display commands.
- **Hardware test matrix:** `example/integration_test/printer_matrix_test.dart` and
  `docs/TEST_MATRIX.md`. A TM-m30 over Bluetooth was tested on Android and iOS: every print setting,
  plus status, information, settings writes and monitoring. No plugin defects were found; values
  the TM-m30 doesn't support are recorded as rejected or ignored.
- Example app: Printer, Display and Scanner tabs.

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
