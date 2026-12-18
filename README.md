# Flutter Epson ePOS SDK

Discover Epson ePOS printers (TCP, Bluetooth, USB) and print to them from Flutter.

Fork of [ImTung/flutter_epson_epos](https://github.com/ImTung/flutter_epson_epos).

| Platform | Status | Bundled Epson SDK |
|---|---|---|
| Android | ✅ | ePOS2 Android 2.35.0 |
| iOS | ✅ (Swift) | ePOS2 iOS 2.27.0 (`libepos2.xcframework`) |

Requires Flutter 3.44+ (the Android side uses AGP 9 built-in Kotlin). iOS 13+.

## Usage

```dart
import 'package:epson_epos/epson_epos.dart';

// Discover (default: all port types, 7s). Cancel early with EpsonEPOS.onCancelDiscovery(),
// which completes the pending onDiscovery with what was found so far.
final printers = await EpsonEPOS.onDiscovery(
  type: EpsonEPOSPortType.BLUETOOTH,
  timeout: const Duration(seconds: 5),
) ?? [];

// Print. The result is a JSON string: {"type", "success", "message", "content"}.
// success is true only once the printer has confirmed the job; on failure, message
// describes the printer status (cover open, out of paper, ...).
final c = EpsonEPOSCommand();
final result = await EpsonEPOS.onPrint(printers.first, [
  c.addTextAlign(EpsonEPOSTextAlign.CENTER),
  c.append('Hello\n'),
  c.addFeedLine(2),
  c.addCut(EpsonEPOSCut.CUT_FEED),
]);
```

Other calls: `getPrinterSetting(printer)` (content: `paperWidth` in mm, `printDensity`, `printSpeed`)
and `setPrinterSetting(printer, paperWidth: 58 | 60 | 70 | 76 | 80, printDensity:, printSpeed:)`.
Density and speed take the SDK's `SETTING_PRINTDENSITY_*` / `SETTING_PRINTSPEED_*` values.

Print jobs are run one at a time; each job connects, prints, waits for the printer's
confirmation (up to 60s) and disconnects.

## App setup

### Android

The plugin declares `BLUETOOTH_SCAN`, `BLUETOOTH_CONNECT` and location permissions. On Android 12+
your app must **request `BLUETOOTH_SCAN` and `BLUETOOTH_CONNECT` at runtime** before Bluetooth discovery
or printing (location on Android 11 and lower).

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

Bluetooth printers must be paired in iOS Settings first.

## Supported printers

- **Single-function models**
    - TM-m10
    - TM-m30
    - TM-m30II
    - TM-m30II-H
    - TM-m30II-NT
    - TM-m30II-S
    - TM-m30II-SL
    - TM-m30III
    - TM-m50
    - TM-m50II
    - TM-m55
    - TM-T20
    - TM-T20II
    - TM-T20III
    - TM-T20IIIL
    - TM-T20X
    - TM-T60
    - TM-T70
    - TM-T70II
    - TM-T81II
    - TM-T81III
    - TM-T82
    - TM-T82II
    - TM-T82III
    - TM-T82IIIL
    - TM-T82X
    - TM-T83II
    - TM-T83III
    - TM-T88V
    - TM-T88VI
    - TM-T88VII
    - TM-T100
    - TM-U220
    - TM-U220II (Android; iOS maps it to TM-U220)
    - TM-U330
    - TM-L90
    - TM-L100
- Mobile models
    - TM-P20
    - TM-P20II
    - TM-P60
    - TM-P60II
    - TM-P80
    - TM-P80II
- Hybrid models
    - TM-H6000V
- TM-i Series
    - TM-T20II-i
    - TM-T70-i (TM-i firmware Ver. 4.0 or later)
    - TM-T82II-i
    - TM-T83II-i
    - TM-T88V-i (TM-i firmware Ver. 4.0 or later)
    - TM-T88VI-iHUB
    - TM-U220-i
- TM-DT Series
    - TM-T70II-DT
    - TM-T70II-DT2
    - TM-T88V-DT
    - TM-T88VI-DT2
    - TM-H6000IV-DT


## Updating the Epson SDKs

- **Android:** copy `ePOS2.jar` to `android/libs/` and `libepos2.so` for **every** ABI
  (`arm64-v8a`, `armeabi-v7a`, `x86`, `x86_64`) to `android/src/main/jniLibs/`, all from the
  **same** SDK release. A jar/`.so` mismatch crashes at runtime with `UnsatisfiedLinkError`.
- **iOS:** replace `ios/libepos2.xcframework` and copy its `Headers/ePOS2.h` over `ios/Classes/ePOS2.h`.
