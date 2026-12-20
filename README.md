# Flutter Epson ePOS SDK

Epson ePOS2 for Flutter: discover devices over TCP, Bluetooth and USB; print receipts with
barcodes, QR codes, images, ruled lines and page mode; watch printer status; manage printer
settings; and drive customer displays, barcode scanners, card readers, cash changers, payment
terminals, hybrid (slip/MICR) printers and liner-free label printers.

Fork of [ImTung/flutter_epson_epos](https://github.com/ImTung/flutter_epson_epos).

| Platform | Status | Bundled Epson SDK |
|---|---|---|
| Android | ✅ | ePOS2 Android 2.39.0 |
| iOS | ✅ (Swift) | ePOS2 iOS 2.39.0 (`libepos2.xcframework`, dynamic) |

Requires Flutter 3.44+ / Dart 3.12+ (the Android side uses AGP 9 built-in Kotlin), Android 5.0+
(minSdk 21) and iOS 13+.

- [Quick start](#quick-start)
- [Printing](#printing)
- [Status, monitoring and events](#status-monitoring-and-events)
- [Printer management](#printer-management)
- [Other devices](#other-devices)
- [Errors](#errors)
- [Migrating from 0.1 (the `EpsonEPOS` API)](#migrating-from-01-the-epsonepos-api)
- [App setup](#app-setup)
- [Supported printers](#supported-printers)
- [Hardware test matrix](#hardware-test-matrix)
- [Updating the Epson SDKs](#updating-the-epson-sdks)

Every public class and method has API documentation (`dart doc` generates it); this README is the
overview.

## Quick start

```dart
import 'package:epson_epos/epson_epos.dart';

final devices = await EpsonEpos.discover(timeout: const Duration(seconds: 5));
final device = devices.first;

final printer = await EpsonPrinter.connect(
  device.target,                 // e.g. "TCP:192.168.1.20", "BT:00:01:90:..."
  series: device.series!,        // matched from the model name; null for unknown models
);
try {
  const c = EpsonPrintCommand();
  await printer.print([
    c.addTextAlign(EpsonAlign.center),
    c.addTextSize(2, 2),
    c.addText('Hello\n'),
    c.addTextSize(1, 1),
    c.addQrCode('https://example.com'),
    c.addFeedLine(2),
    c.addCut(EpsonCutType.cutFeed),
  ]);
} finally {
  await printer.disconnect();
}
```

A connection stays open until `disconnect`, so a printer can take many jobs (and report events)
on one connection. Calls on one device run one at a time, in order; different devices don't wait
for each other.

## Printing

`EpsonPrintCommand` builds the commands (named after the SDK's `add*` methods);
`EpsonPrinter.print` sends them and returns once the printer confirms the job (an
`EpsonPrintResult`). Optional arguments left out use the SDK's default; in `addTextStyle` an
attribute left out is reset to its default, not kept.

| Area | Commands |
|---|---|
| Text | `addText`, `addTextAlign`, `addTextFont`, `addTextSize`, `addTextStyle`, `addTextSmooth`, `addTextLang`, `addTextRotate`, `addLineSpace`, `addHPosition` |
| Feed and cut | `addFeedLine`, `addFeedUnit`, `addFeedPosition`, `addCut` (incl. full cuts), `addLayout` (label / black-mark paper) |
| Graphics | `addImage` (PNG/JPEG bytes; color, mode, halftone, brightness, compression), `addLogo` (stored in the printer) |
| Codes | `addBarcode` (17 types, HRI, font, size), `addSymbol` (QR, PDF417, MaxiCode, DataMatrix, Aztec, GS1 DataBar), `addQrCode` |
| Ruled lines | `addHLine`, `addVLineBegin` / `addVLineEnd` (receipt printers that support them) |
| Page mode | `addPageBegin`, `addPageArea`, `addPageDirection`, `addPagePosition`, `addPageLine`, `addPageRectangle`, `addPageEnd`, `addRotateBegin` / `addRotateEnd` |
| Hardware | `addPulse` (open the cash drawer), `addSound` (buzzer), `addCommand` (raw ESC/POS bytes) |

Not every model supports every command or value, and an unsupported one usually prints nothing
instead of failing. Barcode and 2D-code data that doesn't suit the type is also skipped without an
error. Check new layouts on the printer itself; `docs/TEST_MATRIX.md` records what was checked on
which model.

Pass `lang:` to `EpsonPrinter.connect` (e.g. `EpsonPrinterLang.japanese`) for printers with a Japanese,
Chinese, Korean, Thai or Vietnamese character set, and `addTextLang` per text block.

Several jobs on one connection:

```dart
await printer.transaction(() async {
  await printer.print(customerCopy);
  await printer.print(merchantCopy);
});
```

## Status, monitoring and events

```dart
final status = await printer.status();      // EpsonPrinterStatus: online, coverOpen, paper, error, ...
if (!status.isReady) print(status);

final sub = printer.events.listen((event) {
  switch (event) {
    case EpsonStatusChanged(:final event):      // EpsonPrinterEvent, e.g. paperNearEnd, coverOpen
      print('status: $event');
    case EpsonConnectionChanged(:final event):  // reconnecting, reconnect, disconnect
      print('connection: $event');
    case EpsonPrintJobFinished(:final result):  // a result that arrived after its call timed out
      print('late job: $result');
    case EpsonLabelPrinted():                   // LFC printers only
      break;
  }
});
await printer.startMonitor(interval: const Duration(seconds: 3));
```

Also: `networkStatus()` (Wi-Fi signal, SSID; network printers), `printJobStatus(printJobId)`
(only printers that keep job results; others time out).

## Printer management

| Call | What it does |
|---|---|
| `information()` | Printer JSON: serial number, product, spec, thermal head, maintenance |
| `maintenanceCounter(type)` / `resetMaintenanceCounter(type)` | Paper fed, autocutter count |
| `settings()` / `setSettings(paperWidth:, printDensity:, printSpeed:)` | The common settings. The printer restarts to apply a change, and ignores values it doesn't support without an error, so reconnect and read them back |
| `settingsEx()` / `setSettingsEx(json)` / `verifyPassword()` | Every setting, as Epson's JSON (`password:` and `verifyCertificate:` for protected printers) |
| `forceRecover`, `forceReset`, `forcePulse`, `forceStopSound`, `forceCommand` | Run at once, bypassing the queue (e.g. open the drawer while a job is stuck) |
| `admin()` / `location()` | Values set on the printer |
| `EpsonEpos.sdkVersion()`, `EpsonEpos.setLogSettings(...)` | SDK version and Epson's own logging (to send to Epson support) |
| `EpsonEpos.pairBluetooth()` / `unpairBluetooth()` | **iOS only**: pair a Bluetooth printer from the app |

Firmware update is not exposed.

## Other devices

Each device has a `connect`, `events`, `isConnected()`, `admin()`, `location()` and `disconnect()`.
Every `connect` takes `bufferDuringReconnect:` (send data queued while the SDK reconnects; the SDK
default is yes).
Use `EpsonEpos.discover(deviceType: ...)` to find them (`EpsonDeviceType.display`, `.scanner`,
`.msr`, `.cchanger`, `.cat`, or `null` for everything).

**Customer display** (DM-D30, DM-D70, DM-D110, DM-D210):

```dart
final display = await EpsonLineDisplay.connect(target, model: EpsonDisplayModel.d30);
const d = EpsonDisplayCommand();
await display.show([
  d.initialize(),
  d.text('Total', x: 1, y: 1),
  d.text('\$12.50', x: 14, y: 2),
  d.setBrightness(EpsonBrightness.percent60),
]);
```

Also windows and text areas, marquee and reverse text, cursor, blink, clock, QR codes, images
and slide shows, background colours (DM-D70/D110/D210).

**Barcode scanner and card reader:**

```dart
final scanner = await EpsonBarcodeScanner.connect(target);
scanner.scans.listen((data) => print('scanned $data'));

final msr = await EpsonMsr.connect(target);
msr.swipes.listen((card) => print(card.accountNumber));
```

**Cash changer:** `readCashCount`, `beginDeposit` / `pauseDeposit` / `restartDeposit` /
`endDeposit(config)` (progress as `EpsonCashDepositChanged` events), `dispenseChange(amount)`,
`dispenseCash(counts)`, `collectCash`, `openDrawer`, `sendCommand`, `sendDirectIO`,
`setCountMode`, `setLeftCash`, `oposError()`.

**Payment terminal (CAT):** `authorizeSales` / `authorizeVoid` / `authorizeRefund` /
`authorizeCompletion`, `checkCard` (read a card without charging), `cashDeposit`, `accessDailyLog`, `sendDirectIO`, `checkConnection`,
`clearOutput` (aborts the running operation), `scanCode`, `scanData`, training mode, `setTimeout`.
A declined payment returns an `EpsonCatResult` with `success == false`; it doesn't throw.

**Hybrid printer** (TM-H6000): `selectPaperType` then `print`, `waitInsertion` / `cancelInsertion`,
`ejectPaper`, `readMicr` (cheques), `cleanMicrReader`, `status()`, plus monitoring, transactions
and force commands.

**Liner-free label printer** (TM-L90LFC, TM-L100): `EpsonLfcPrinter.connect(target, series:)`,
`print(commands, jobNumber:)` (returns when accepted; `EpsonLabelPrinted` follows), `status()`.

Ruled lines and `addLayout` are receipt-printer only. LFC printers support monitoring (without an
interval) but not transactions or force commands, and report no connection events or
admin/location (null).

## Errors

Every call throws a `PlatformException` on failure. Its `code` is:

- an SDK error status (`ERR_CONNECT`, `ERR_TIMEOUT`, `ERR_IN_USE`, ... — see `EpsonErrorStatus`),
- an SDK callback code (`CODE_ERR_COVER_OPEN`, `CODE_ERR_EMPTY`, ... — see `EpsonCallbackCode`,
  `EpsonCashChangerCode`, `EpsonCatCode`); for a failed print, `details` is the `EpsonPrintResult`
  (or `EpsonHybridResult` / `EpsonLfcSendResult`) with the printer status,
- or one of the plugin's own: `UNKNOWN_HANDLE` (already disconnected), `UNKNOWN_CONSTANT`,
  `INVALID_COMMAND` (a bad command; nothing was printed), `INVALID_ARGUMENT`, `TIMEOUT` (no answer
  from the device), `DISCONNECTED` (disconnected while waiting), `UNSUPPORTED`.

Constants cross between Dart and the platforms by their SDK names, because Android and iOS use
different values for some of them. A value this plugin doesn't know arrives as `VALUE_<n>`.

## Migrating from 0.1 (the `EpsonEPOS` API)

0.2.0 removes the original static API: `EpsonEPOS`, `EpsonPrinterModel`, `EpsonPrinterResponse`,
`EpsonEPOSCommand`, the `EpsonEPOS*` enums, `EpsonEPOSHelper` and `epsonSeries`. Its calls replied
with JSON strings; the typed API returns objects and throws `PlatformException` on failure.

| 0.1 | 0.2 |
|---|---|
| `EpsonEPOS.onDiscovery(type: EpsonEPOSPortType.ALL)` | `EpsonEpos.discover(portType: EpsonPortType.all)` → `List<EpsonDevice>` |
| `EpsonEPOS.onCancelDiscovery()` | `EpsonEpos.stopDiscovery()` |
| `EpsonPrinterModel` (`target`, `series`, `model`, addresses) | `EpsonDevice` (`target`, `series`, `deviceName`, addresses) |
| `EpsonEPOS.onPrint(printer, commands)` → JSON `success` / `message` | `EpsonPrinter.connect(target, series:)`, then `print(commands)` → `EpsonPrintResult`, or a `PlatformException` whose `code` says why |
| `onPrint(..., lang: EpsonEPOSPrintLang.MODEL_KOREAN)` | `EpsonPrinter.connect(..., lang: EpsonPrinterLang.korean)` |
| `getPrinterSetting(printer)` → `paperWidth` in mm, density/speed as raw SDK values | `printer.settings()` → `EpsonPaperWidth`, `EpsonPrintDensity`, `EpsonPrintSpeed` |
| `setPrinterSetting(printer, paperWidth: 58)` | `printer.setSettings(paperWidth: EpsonPaperWidth.mm58)` |
| `EpsonEPOSCommand()` | `const EpsonPrintCommand()` |
| `append(text)` | `addText(text)` |
| `addTextAlign(EpsonEPOSTextAlign.CENTER)`, `addAlign(...)` | `addTextAlign(EpsonAlign.center)` |
| `addTextFont(EpsonEPOSFont.FONT_B)` | `addTextFont(EpsonFont.b)` |
| `addTextStyle(color: EpsonEPOSColor.COLOR_1)` | `addTextStyle(color: EpsonColor.color1)` |
| `addCut(EpsonEPOSCut.CUT_FEED)`, `addCutType(...)` | `addCut(EpsonCutType.cutFeed)` |
| `appendBitmap(base64, w, h, x, y)` | `addImage(bytes, width: w, height: h, x: x, y: y)` |
| `rawData(bytes)` | `addCommand(bytes)` |
| `addBarcode(..., font: EpsonEPOSFont.FONT_A)` | `addBarcode(..., font: EpsonFont.a)` |

A 0.1 call connected, printed and disconnected each time. In 0.2 keep the `EpsonPrinter` for as
long as you print, and call `disconnect()` when done. A Bluetooth printer takes one connection at a
time, so disconnect before another app or phone needs it. For a one-off job:

```dart
final printer = await EpsonPrinter.connect(device.target, series: device.series!);
try {
  await printer.print(commands);
} on PlatformException catch (e) {
  showError(e.message ?? e.code);   // e.g. CODE_ERR_COVER_OPEN, CODE_ERR_EMPTY, ERR_CONNECT
} finally {
  await printer.disconnect();
}
```

To keep a stored printer working across the upgrade, keep its `target` and series name, and
restore them with `EpsonPrinterSeries.fromSdkName(name)`; the 0.1 `series` strings (e.g. "TM_M30")
are the same SDK names.

## App setup

### Android

The plugin declares `BLUETOOTH_SCAN`, `BLUETOOTH_CONNECT` and location permissions. On Android 12+
your app must **request `BLUETOOTH_SCAN` and `BLUETOOTH_CONNECT` at runtime** before Bluetooth
discovery or connecting (location on Android 11 and lower).

**USB devices** also need, in your app's `AndroidManifest.xml`:

```xml
<uses-feature android:name="android.hardware.usb.host" android:required="false" />
<!-- inside your launcher <activity>: lets Android grant USB access when an Epson device is plugged in -->
<intent-filter>
  <action android:name="android.hardware.usb.action.USB_DEVICE_ATTACHED" />
</intent-filter>
<meta-data android:name="android.hardware.usb.action.USB_DEVICE_ATTACHED"
           android:resource="@xml/device_filter" />
```

and `android/app/src/main/res/xml/device_filter.xml` (1208 = Epson's USB vendor ID):

```xml
<resources>
  <usb-device vendor-id="1208" />
</resources>
```

R8/ProGuard: the plugin ships keep rules for the Epson SDK (`consumer-rules.pro`), so minified
release builds work without extra configuration.

Android-only discovery options: `epsonNameFilter` (on by default in the SDK; `false` lists non-Epson devices too), `includeBondedDevices` (also list previously paired devices), `usbDeviceName`.

### iOS

Add to your app's `Info.plist`:

```xml
<key>NSBluetoothAlwaysUsageDescription</key>
<string>Used to find and print to receipt printers.</string>
<key>NSLocalNetworkUsageDescription</key>
<string>Used to find and print to receipt printers on your network.</string>
<key>UISupportedExternalAccessoryProtocols</key>
<array>
  <string>com.epson.escpos</string>
</array>
```

Bluetooth printers must be paired first, in iOS Settings or with `EpsonEpos.pairBluetooth()`.

The plugin supports both Swift Package Manager (`ios/epson_epos/Package.swift`) and CocoaPods
(`ios/epson_epos.podspec`); Flutter picks whichever your app uses. Either way, Epson's
`libepos2.framework` is embedded in the app with its own privacy manifest. iOS 13 or later.

## Supported printers

`EpsonPrinterSeries` lists every series; `EpsonDevice.series` / `seriesForModel` match a model
name such as "TM-m30III-H" to one. Models include:

- **Single-function:** TM-m10, TM-m30 / II / II-H / II-NT / II-S / II-SL / III, TM-m50 / II,
  TM-m55, TM-T20 / II / III / IIIL / X, TM-T60, TM-T70 / II, TM-T81II / III, TM-T82 / II / III /
  IIIL / X, TM-T83II / III, TM-T88V / VI / VII, TM-T90, TM-T100, TM-U220, TM-U220II, TM-U330, TM-L90, TM-L100, TS-100
- **Mobile:** TM-P20 / II, TM-P60 / II, TM-P80 / II
- **Hybrid:** TM-H6000V (use `EpsonHybridPrinter` for slip and MICR)
- **Liner-free:** TM-L90LFC, TM-L100 (`EpsonLfcPrinter`)
- **TM-i:** TM-T20II-i, TM-T70-i, TM-T82II-i, TM-T83II-i, TM-T88V-i, TM-T88VI-iHUB, TM-U220-i
  (TM-i firmware 4.0 or later for TM-T70-i / TM-T88V-i)
- **TM-DT:** TM-T70II-DT / DT2, TM-T88V-DT, TM-T88VI-DT2, TM-H6000IV-DT

## Hardware test matrix

`example/integration_test/printer_matrix_test.dart` runs every printer call and every value of
every print setting on a real printer, and `tool/matrix_report.py` turns the results into
[`docs/TEST_MATRIX.md`](docs/TEST_MATRIX.md). Each case prints as a separate job labelled with its
case id. A case counts as passed only when the call works and the value is one Epson's manual lists
for the model; what a person saw on the paper is recorded separately. So far it has run on a TM-m30
over Bluetooth from Android and iOS. Run it on each new printer model before relying on it; the
document explains how.

## Updating the Epson SDKs

1. **Android:** copy `ePOS2.jar` to `android/libs/` and `libepos2.so` for **every** ABI
   (`arm64-v8a`, `armeabi-v7a`, `x86`, `x86_64`) to `android/src/main/jniLibs/`, all from the
   **same** SDK release. A jar/`.so` mismatch crashes at runtime with `UnsatisfiedLinkError`.
2. **iOS:** replace `ios/epson_epos/libepos2.xcframework` with the SDK's **dynamic** `libepos2.xcframework`
   (not `libepos2-static.xcframework`; don't ship both), then run `pod install` in `example/ios`.
   The Swift code imports it as the `libepos2` module, and the framework carries Epson's privacy
   manifest.
3. Regenerate the constant tables (Dart enums, Kotlin and Swift maps) and check the output for
   constants that changed or exist on one platform only:

   ```sh
   python3 tool/gen_constants.py
   ```

4. If the platform contract changed (`pigeons/epos.dart`): `dart run pigeon --input pigeons/epos.dart`.
5. `flutter test`, `flutter analyze`, the Kotlin unit tests (`./gradlew :epson_epos:testDebugUnitTest`
   in `example/android`) and `flutter test integration_test` in `example/` on a device or emulator.

The Epson SDK binaries are licensed by Seiko Epson (see their EULA); don't publish this repository
publicly.
