#!/usr/bin/env python3
"""Generates the Epson ePOS2 constant tables shared by Dart, Kotlin and Swift.

Epson's Android and iOS SDKs use the same constant *names* but not always the same
*values* (e.g. CUT_FEED is 1 on Android and 0 on iOS), so values never cross the
platform channel: Dart sends and receives names, and each platform maps them to its
own SDK's values with the tables generated here.

Only names that exist in BOTH SDKs are emitted; the rest are reported. The generated
Kotlin and Swift reference the SDK symbols directly, so each compiler verifies them.

Usage (from the repo root, after updating the SDKs):
    python3 tool/gen_constants.py [--javap PATH]
"""
import argparse
import os
import re
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
JAR = os.path.join(ROOT, "android/libs/ePOS2.jar")
HEADER = os.path.join(ROOT, "ios/epson_epos/libepos2.xcframework/ios-arm64/libepos2.framework/Headers/ePOS2.h")
OUT_KT = os.path.join(ROOT, "android/src/main/kotlin/com/tlt/epson_epos/EposConstants.g.kt")
OUT_SWIFT = os.path.join(ROOT, "ios/epson_epos/Sources/epson_epos/EposConstants.g.swift")
OUT_DART = os.path.join(ROOT, "lib/src/constants.g.dart")

PKG = "com.epson.epos2"

# Android classes to read constants from, by short name.
CLASSES = {
    "Printer": f"{PKG}.printer.Printer",
    "CommonPrinter": f"{PKG}.printer.CommonPrinter",
    "HybridPrinter": f"{PKG}.printer.HybridPrinter",
    "LFCPrinter": f"{PKG}.printer.LFCPrinter",
    "Discovery": f"{PKG}.discovery.Discovery",
    "Log": f"{PKG}.Log",
    "ConnectionListener": f"{PKG}.ConnectionListener",
    "Epos2CallbackCode": f"{PKG}.Epos2CallbackCode",
    "Epos2Exception": f"{PKG}.Epos2Exception",
    "LineDisplay": f"{PKG}.linedisplay.LineDisplay",
    "BarcodeScanner": f"{PKG}.barcodescanner.BarcodeScanner",
    "Msr": f"{PKG}.msr.Msr",
    "CashChanger": f"{PKG}.cashchanger.CashChanger",
    "Cat": f"{PKG}.cat.Cat",
    "CatCallbackCode": f"{PKG}.cat.Epos2CallbackCode",
    "CChangerCallbackCode": f"{PKG}.cashchanger.Epos2CallbackCode",
}

# (Dart enum, group key, Android classes to search in order, name regex,
#  prefix to strip for the Dart value name, iOS name prefix override)
# Status-change events. The printer classes also define the connection events (RECONNECTING,
# RECONNECT, DISCONNECT), which share values with ONLINE/OFFLINE/POWER_OFF; they belong to
# connectionEvent, so keep them out of the status groups.
STATUS_EVENT = r"EVENT_(?!RECONNECT|DISCONNECT)\w+"

# Android names whose iOS constant is spelled differently.
IOS_ALIASES = {"EVENT_REMOVAL_DETECT_UNKNOWN": "EVENT_REMOVAL_DETECT_UNKOWN"}

# The iOS name is "EPOS2_" + (ios_prefix or "") + the Android name minus `ios_strip`.
GROUPS = [
    # --- printer commands ---
    ("EpsonAlign", "align", ["Printer", "CommonPrinter"], r"ALIGN_\w+", "ALIGN_", None),
    ("EpsonTextLang", "textLang", ["Printer", "CommonPrinter"], r"LANG_\w+", "LANG_", None),
    ("EpsonPrinterLang", "printerLang", ["Printer", "CommonPrinter"], r"MODEL_(ANK|JAPANESE|CHINESE|TAIWAN|KOREAN|THAI|SOUTHASIA)", "MODEL_", None),
    ("EpsonFont", "font", ["Printer", "CommonPrinter"], r"FONT_\w+", "FONT_", None),
    ("EpsonColor", "color", ["Printer", "CommonPrinter"], r"COLOR_\w+", "", None),
    ("EpsonImageMode", "imageMode", ["Printer", "CommonPrinter"], r"MODE_(MONO|GRAY16|MONO_HIGH_DENSITY)", "MODE_", None),
    ("EpsonHalftone", "halftone", ["Printer", "CommonPrinter"], r"HALFTONE_\w+", "HALFTONE_", None),
    ("EpsonCompress", "compress", ["Printer", "CommonPrinter"], r"COMPRESS_\w+", "COMPRESS_", None),
    ("EpsonBarcodeType", "barcode", ["Printer", "CommonPrinter"], r"BARCODE_\w+", "BARCODE_", None),
    ("EpsonHri", "hri", ["Printer", "CommonPrinter"], r"HRI_\w+", "HRI_", None),
    ("EpsonSymbolType", "symbol", ["Printer", "CommonPrinter"], r"SYMBOL_\w+", "SYMBOL_", None),
    ("EpsonSymbolLevel", "level", ["Printer", "CommonPrinter"], r"LEVEL_\w+", "", None),
    ("EpsonLineStyle", "line", ["Printer", "CommonPrinter"], r"LINE_\w+", "LINE_", None),
    ("EpsonDirection", "direction", ["Printer", "CommonPrinter"], r"DIRECTION_\w+", "DIRECTION_", None),
    ("EpsonCutType", "cut", ["Printer", "CommonPrinter"], r"(FULL_)?CUT_\w+", "", None),
    ("EpsonDrawer", "drawer", ["Printer", "CommonPrinter"], r"DRAWER_(2PIN|5PIN)", "", None),
    ("EpsonPulse", "pulse", ["Printer", "CommonPrinter"], r"PULSE_\d+", "", None),
    ("EpsonSoundPattern", "soundPattern", ["Printer", "CommonPrinter"], r"PATTERN_\w+", "", None),
    ("EpsonFeedPosition", "feedPosition", ["Printer", "CommonPrinter"], r"FEED_(PEELING|CUTTING|CURRENT_TOF|NEXT_TOF)", "FEED_", None),
    ("EpsonLayoutType", "layout", ["Printer", "CommonPrinter"], r"LAYOUT_\w+", "LAYOUT_", None),
    ("EpsonPrinterSeries", "series", ["Printer", "CommonPrinter"], r"(TM_\w+|EU_M30|SB_M30|SB_H50|TS_100)", "", None),
    # --- status values ---
    ("EpsonTriState", "bool", ["Printer", "CommonPrinter"], r"(TRUE|FALSE|UNKNOWN)", "", None),
    ("EpsonPaperStatus", "paper", ["Printer", "CommonPrinter"], r"PAPER_(OK|NEAR_END|EMPTY)", "PAPER_", None),
    ("EpsonPanelSwitch", "panelSwitch", ["Printer", "CommonPrinter"], r"SWITCH_(ON|OFF)", "SWITCH_", None),
    ("EpsonDrawerStatus", "drawerStatus", ["Printer", "CommonPrinter"], r"DRAWER_(HIGH|LOW)", "DRAWER_", None),
    ("EpsonPrinterError", "printerError", ["Printer", "CommonPrinter"], r"(NO_ERR|MECHANICAL_ERR|AUTOCUTTER_ERR|UNRECOVER_ERR|AUTORECOVER_ERR)", "", None),
    ("EpsonAutoRecoverError", "autoRecoverError", ["Printer", "CommonPrinter"], r"(HEAD_OVERHEAT|MOTOR_OVERHEAT|BATTERY_OVERHEAT|WRONG_PAPER|COVER_OPEN)", "", None),
    ("EpsonBatteryLevel", "batteryLevel", ["Printer", "CommonPrinter"], r"BATTERY_LEVEL_\d", "", None),
    ("EpsonUnrecoverError", "unrecoverError", ["Printer", "CommonPrinter"], r"(HIGH_VOLTAGE_ERR|LOW_VOLTAGE_ERR)", "", None),
    ("EpsonRemovalWaiting", "removalWaiting", ["Printer", "CommonPrinter"], r"REMOVAL_WAIT_\w+", "REMOVAL_WAIT_", None),
    ("EpsonPaperTakenSensor", "paperTakenSensor", ["Printer", "CommonPrinter"], r"REMOVAL_DETECT_\w+", "REMOVAL_DETECT_", None),
    ("EpsonWifiSignal", "wifiSignal", ["Printer", "CommonPrinter"], r"WIFI_SIGNAL_\w+", "WIFI_SIGNAL_", None),
    # --- events and codes ---
    ("EpsonPrinterEvent", "printerEvent", ["Printer", "CommonPrinter"], STATUS_EVENT, "EVENT_", None),
    ("EpsonConnectionEvent", "connectionEvent", ["ConnectionListener"], r"EVENT_\w+", "EVENT_", None),
    ("EpsonCallbackCode", "callbackCode", ["Epos2CallbackCode"], r"CODE_\w+", "CODE_", None),
    ("EpsonErrorStatus", "errorStatus", ["Epos2Exception"], r"ERR_\w+", "ERR_", None),
    # --- printer management ---
    ("EpsonMaintenanceCounter", "maintenanceCounter", ["Printer", "CommonPrinter"], r"MAINTENANCE_COUNTER_\w+", "MAINTENANCE_COUNTER_", None),
    ("EpsonSettingType", "settingType", ["Printer", "CommonPrinter"], r"SETTING_(PAPERWIDTH|PRINTDENSITY|PRINTSPEED)", "SETTING_", "PRINTER_"),
    ("EpsonPaperWidth", "paperWidth", ["Printer", "CommonPrinter"], r"SETTING_PAPERWIDTH_\d+_\d", "SETTING_PAPERWIDTH_", "PRINTER_"),
    ("EpsonPrintDensity", "printDensity", ["Printer", "CommonPrinter"], r"SETTING_PRINTDENSITY_(\d+|DIP)", "SETTING_PRINTDENSITY_", "PRINTER_"),
    ("EpsonPrintSpeed", "printSpeed", ["Printer", "CommonPrinter"], r"SETTING_PRINTSPEED_\d+", "SETTING_PRINTSPEED_", "PRINTER_"),
    # --- line display ---
    ("EpsonDisplayModel", "displayModel", ["LineDisplay"], r"DM_\w+", "DM_", None),
    ("EpsonDisplayScroll", "scrollMode", ["LineDisplay"], r"SCROLL_\w+", "SCROLL_", None),
    ("EpsonCursorMove", "cursorMove", ["LineDisplay"], r"MOVE_\w+", "MOVE_", None),
    ("EpsonCursorType", "cursorType", ["LineDisplay"], r"CURSOR_\w+", "CURSOR_", None),
    ("EpsonDisplayLang", "displayLang", ["LineDisplay"], r"LANG_\w+", "LANG_", None),
    ("EpsonMarqueeFormat", "marquee", ["LineDisplay"], r"MARQUEE_\w+", "MARQUEE_", None),
    ("EpsonBrightness", "brightness", ["LineDisplay"], r"BRIGHTNESS_\d+", "BRIGHTNESS_", None),
    ("EpsonScreenMode", "screenMode", ["LineDisplay"], r"(LANDSCAPE_|PORTRAIT_)?LAYOUT_MODE_\d+", "", None),
    ("EpsonDisplayRows", "displayRows", ["LineDisplay"], r"(ALL|ODD|EVEN)_ROWS", "", None),
    ("EpsonDisplaySymbol", "displaySymbol", ["LineDisplay"], r"SYMBOL_\w+", "SYMBOL_", None),
    ("EpsonDisplaySymbolLevel", "displayLevel", ["LineDisplay"], r"LEVEL_\w+", "", None),
    # --- cash changer ---
    ("EpsonCashChangerCode", "cchangerCode", ["CChangerCallbackCode"], r"CODE_\w+", "CODE_", "CCHANGER_"),
    ("EpsonDepositStatus", "depositStatus", ["CashChanger"], r"STATUS_(BUSY|END|ERR|PAUSE)", "STATUS_", "CCHANGER_"),
    ("EpsonCashChangerStatusUpdate", "cchangerSue", ["CashChanger"], r"SUE_\w+", "SUE_", "CCHANGER_"),
    ("EpsonCashUnitStatus", "cashUnitStatus", ["CashChanger"], r"ST_\w+", "ST_", None),
    ("EpsonCollectType", "collect", ["CashChanger"], r"COLLECT_\w+", "COLLECT_", None),
    ("EpsonCountMode", "countMode", ["CashChanger"], r"COUNT_MODE_\w+", "COUNT_MODE_", None),
    ("EpsonDepositConfig", "depositConfig", ["CashChanger"], r"DEPOSIT_\w+", "DEPOSIT_", None),
    # --- payment terminal (CAT) ---
    ("EpsonCatCode", "catCode", ["CatCallbackCode"], r"CODE_\w+", "CODE_", "CAT_"),
    ("EpsonCatService", "catService", ["Cat"], r"SERVICE_\w+", "SERVICE_", None),
    ("EpsonPaymentCondition", "paymentCondition", ["Cat"], r"PAYMENT_CONDITION_\w+", "PAYMENT_CONDITION_", None),
    ("EpsonCatStatusUpdate", "catSue", ["Cat"], r"SUE_\w+", "SUE_", "CAT_"),
    # --- hybrid (slip/MICR) and liner-free label printers ---
    ("EpsonHybridEvent", "hybridEvent", ["HybridPrinter", "CommonPrinter"], STATUS_EVENT, "EVENT_", None),
    ("EpsonInsertionWaiting", "insertionWaiting", ["HybridPrinter"], r"INSERTION_WAIT_\w+", "INSERTION_WAIT_", None),
    ("EpsonHybridMethod", "hybridMethod", ["HybridPrinter"], r"METHOD_\w+", "METHOD_", None),
    ("EpsonMicrFont", "micrFont", ["HybridPrinter"], r"MICR_FONT_\w+", "MICR_FONT_", None),
    ("EpsonPaperType", "paperType", ["HybridPrinter"], r"PAPER_TYPE_\w+", "PAPER_TYPE_", None),
    ("EpsonSlipPaper", "slipPaper", ["HybridPrinter"], r"SLIP_PAPER_\w+", "SLIP_PAPER_", None),
    ("EpsonLfcEvent", "lfcEvent", ["LFCPrinter", "CommonPrinter"], STATUS_EVENT, "EVENT_", None),
    ("EpsonLfcSeries", "lfcSeries", ["LFCPrinter"], r"TM_\w+", "", None),
    # --- discovery and logging ---
    ("EpsonPortType", "portType", ["Discovery"], r"PORTTYPE_\w+", "PORTTYPE_", None),
    ("EpsonDeviceType", "deviceType", ["Discovery"], r"TYPE_\w+", "TYPE_", None),
    ("EpsonLogPeriod", "logPeriod", ["Log"], r"PERIOD_\w+", "PERIOD_", None),
    ("EpsonLogOutput", "logOutput", ["Log"], r"OUTPUT_\w+", "OUTPUT_", None),
    ("EpsonLogLevel", "logLevel", ["Log"], r"LOGLEVEL_\w+", "LOGLEVEL_", None),
]


def find_javap(explicit):
    if explicit:
        return explicit
    for candidate in [shutil.which("javap"),
                      "/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/javap"]:
        if candidate and os.path.exists(candidate):
            return candidate
    sys.exit("javap not found: pass --javap")


def android_constants(javap):
    """{class short name: {constant name: value}}"""
    out = {}
    for short, fq in CLASSES.items():
        text = subprocess.run([javap, "-cp", JAR, "-constants", fq],
                              capture_output=True, text=True, check=True).stdout
        out[short] = {m.group(1): int(m.group(2)) for m in
                      re.finditer(r"static final int (\w+) = (-?\d+);", text)}
    return out


def ios_constants():
    """{name without EPOS2_: 'enum' | 'define'}"""
    text = open(HEADER).read()
    names = {}
    for m in re.finditer(r"^#define EPOS2_(\w+)\s", text, re.M):
        names[m.group(1)] = "define"
    for m in re.finditer(r"^\s*EPOS2_(\w+)\s*(=[^,\n]*)?,?\s*$", text, re.M):
        names.setdefault(m.group(1), "enum")
    return names


def camel(name):
    parts = name.lower().split("_")
    out = parts[0] + "".join(p.capitalize() for p in parts[1:])
    return out


# Value names that would start with a digit get this prefix instead (SETTING_PAPERWIDTH_58_0 -> mm58).
DIGIT_PREFIX = {"paperWidth": "mm", "printDensity": "percent", "printSpeed": "speed", "brightness": "percent"}


def dart_value_name(name, strip, group_key):
    rest = name[len(strip):] if strip and name.startswith(strip) else name
    ident = camel(rest)
    if not ident or not ident[0].isalpha():
        if group_key in DIGIT_PREFIX:
            ident = DIGIT_PREFIX[group_key] + re.sub(r"_0$", "", rest).lower()
        else:
            ident = camel(name)
    if ident in {"true", "false", "null", "default", "new", "in", "is"}:
        ident = ident + "Value"
    return ident


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--javap")
    args = ap.parse_args()
    android = android_constants(find_javap(args.javap))
    ios = ios_constants()

    groups = []  # (dart enum, key, [(name, android class, ios name, ios kind, dart name)])
    android_only = []
    for dart_enum, key, classes, pattern, strip, ios_prefix in GROUPS:
        entries, seen = [], set()
        for cls in classes:
            for name in android[cls]:
                if name in seen or not re.fullmatch(pattern, name):
                    continue
                seen.add(name)
                ios_name = (ios_prefix or "") + IOS_ALIASES.get(name, name)
                if ios_name not in ios:
                    # Kept for Android (the SDK can report it there); iOS never uses it.
                    android_only.append(f"{key}.{name}")
                    entries.append((name, cls, None, None, dart_value_name(name, strip, key)))
                    continue
                entries.append((name, cls, ios_name, ios[ios_name],
                                dart_value_name(name, strip, key)))
        entries.sort(key=lambda e: e[0])
        if not entries:
            sys.exit(f"group {key} matched nothing")
        groups.append((dart_enum, key, entries))

    write_kotlin(groups)
    write_swift(groups)
    write_dart(groups)
    total = sum(len(g[2]) for g in groups)
    print(f"{len(groups)} groups, {total} constants")
    if android_only:
        print("Android only (no iOS constant):\n  " + "\n  ".join(android_only))


HEADER_NOTE = "// GENERATED by tool/gen_constants.py from the bundled Epson SDKs. Do not edit."


def write_kotlin(groups):
    lines = [HEADER_NOTE, "package com.tlt.epson_epos", ""]
    lines += ["/** ePOS2 constants by group: SDK name to this platform's value. */",
              "internal object EposConstants {"]
    for _, key, entries in groups:
        lines.append(f"  private val {key}: Map<String, Int> by lazy {{")
        lines.append("    mapOf(")
        for name, cls, *_ in entries:
            # CommonPrinter's statics are reached through Printer (Kotlin resolves inherited Java statics).
            ref = CLASSES["Printer" if cls == "CommonPrinter" else cls]
            lines.append(f'      "{name}" to {ref}.{name},')
        lines.append("    )")
        lines.append("  }")
    lines.append("")
    lines.append("  val groups: Map<String, Map<String, Int>> by lazy {")
    lines.append("    mapOf(")
    for _, key, _ in groups:
        lines.append(f'      "{key}" to {key},')
    lines += ["    )", "  }", "}", ""]
    open(OUT_KT, "w").write("\n".join(lines))


def write_swift(groups):
    lines = [HEADER_NOTE, "import Foundation", "import libepos2", "",
             "/// ePOS2 constants by group: SDK name to this platform's value.",
             "enum EposConstants {"]
    for _, key, entries in groups:
        lines.append(f"  private static func {key}() -> [String: Int32] {{")
        lines.append("    var d: [String: Int32] = [:]")
        for name, _, ios_name, kind, _ in entries:
            if ios_name is None:
                continue
            expr = f"EPOS2_{ios_name}" if kind == "define" else f"EPOS2_{ios_name}.rawValue"
            lines.append(f'    d["{name}"] = Int32({expr})')
        lines.append("    return d")
        lines.append("  }")
    lines.append("")
    lines.append("  static let groups: [String: [String: Int32]] = {")
    lines.append("    var g: [String: [String: Int32]] = [:]")
    for _, key, _ in groups:
        lines.append(f'    g["{key}"] = {key}()')
    lines += ["    return g", "  }()", "}", ""]
    open(OUT_SWIFT, "w").write("\n".join(lines))


# What each group is for, shown as the Dart enum's documentation.
GROUP_DOCS = {
    "align": "Text alignment, for [EpsonPrintCommand.addTextAlign].",
    "textLang": "Language (character set) of printed text, for [EpsonPrintCommand.addTextLang].",
    "printerLang": "The printer's language model, chosen when connecting ([EpsonPrinter.connect]). Chinese, "
                   "Japanese, Korean and Thai text needs the matching model, which the printer must support.",
    "font": "Printer font, for [EpsonPrintCommand.addTextFont] and barcode text ([EpsonPrintCommand.addBarcode]).",
    "color": "Print colour, for text and images. Most printers print only [EpsonColor.color1].",
    "imageMode": "How images are printed: black and white, or 16 grey levels.",
    "halftone": "How grey becomes black and white dots when printing an image.",
    "compress": "How image data is compressed on its way to the printer.",
    "barcode": "One-dimensional barcode types, for [EpsonPrintCommand.addBarcode].",
    "hri": "Where a barcode's human-readable digits (HRI) are printed.",
    "symbol": "Two-dimensional code types, for [EpsonPrintCommand.addSymbol].",
    "level": "Error correction level of a two-dimensional code: L-H for QR codes, 0-8 for PDF417.",
    "line": "Style of ruled lines and page-mode lines and rectangles.",
    "direction": "Print direction of a page in page mode, for [EpsonPrintCommand.addPageDirection].",
    "cut": "Paper cut types, for [EpsonPrintCommand.addCut]. Most receipt printers do partial cuts only.",
    "drawer": "Which cash drawer connector a pulse goes to, for [EpsonPrintCommand.addPulse].",
    "pulse": "Length of the pulse that opens a cash drawer.",
    "soundPattern": "Buzzer sound patterns, for [EpsonPrintCommand.addSound] (printers with a buzzer only).",
    "feedPosition": "Where label or black-mark paper is fed to, for [EpsonPrintCommand.addFeedPosition].",
    "layout": "Paper types for [EpsonPrintCommand.addLayout]: receipt, label and black-mark paper.",
    "series": "Printer series (model families), passed when connecting. [seriesForModel] picks one from a "
              "discovered device name.",
    "bool": "A yes/no/unknown value as the SDK reports it in statuses.",
    "paper": "Paper status: present, nearly empty, or empty.",
    "panelSwitch": "Whether the printer's feed button is pressed.",
    "drawerStatus": "Signal level of the cash drawer's open/closed sensor (which level means open depends on the "
                    "drawer).",
    "printerError": "The printer's error state.",
    "autoRecoverError": "Errors the printer recovers from by itself (for example an overheated print head).",
    "batteryLevel": "Battery level of a battery-powered printer.",
    "unrecoverError": "Errors the printer can't recover from without service.",
    "removalWaiting": "Whether the printer is waiting for printed paper to be removed.",
    "paperTakenSensor": "State of the paper-taken sensor (printers that have one).",
    "wifiSignal": "Wi-Fi signal strength reported by [EpsonPrinter.networkStatus].",
    "printerEvent": "Status changes reported while monitoring a printer ([EpsonPrinter.startMonitor]).",
    "connectionEvent": "Connection changes: reconnecting, reconnected, disconnected.",
    "callbackCode": "Result codes the SDK reports when a print job or other operation finishes.",
    "errorStatus": "Errors the SDK raises when a call fails (`ERR_*`), used as a `PlatformException`'s code.",
    "maintenanceCounter": "Lifetime counters of a printer, for [EpsonPrinter.maintenanceCounter].",
    "settingType": "Printer settings that [EpsonPrinter.settings] reads and [EpsonPrinter.setSettings] writes.",
    "paperWidth": "Paper width setting. Printers support only some widths (the TM-m30: 58 and 80 mm).",
    "printDensity": "Print density setting, in percent.",
    "printSpeed": "Print speed setting, from 1 (slowest) up.",
    "displayModel": "Customer display models, for [EpsonLineDisplay.connect].",
    "scrollMode": "How text scrolls in a customer display window.",
    "cursorMove": "Where to move a customer display's cursor.",
    "cursorType": "Cursor shape of a customer display.",
    "displayLang": "Language (character set) of customer display text.",
    "marquee": "How marquee text scrolls on a customer display.",
    "brightness": "Brightness of a customer display.",
    "screenMode": "Screen layouts of graphic customer displays (DM-D70/D110/D210).",
    "displayRows": "Number of text rows on a graphic customer display.",
    "displaySymbol": "Two-dimensional code types a customer display can show.",
    "displayLevel": "Error correction level of a code shown on a customer display.",
    "cchangerCode": "Result codes of cash changer operations.",
    "depositStatus": "State of a cash changer deposit.",
    "cchangerSue": "Status updates a cash changer reports.",
    "cashUnitStatus": "Fill status of a cash changer's units.",
    "collect": "What a cash changer collects (all cash, or part of it).",
    "countMode": "How a cash changer counts cash.",
    "depositConfig": "How a cash changer handles deposited cash.",
    "catCode": "Result codes of payment terminal (CAT) operations.",
    "catService": "Payment services of a payment terminal (credit, debit, e-money, ...).",
    "paymentCondition": "Payment conditions (lump sum, instalments, ...) of a payment terminal.",
    "catSue": "Status updates a payment terminal reports.",
    "hybridEvent": "Events of a hybrid (receipt and slip) printer.",
    "insertionWaiting": "Whether a hybrid printer is waiting for paper to be inserted.",
    "hybridMethod": "Operations of a hybrid printer, named in its results.",
    "micrFont": "MICR fonts a hybrid printer reads cheques with.",
    "paperType": "Paper a hybrid printer prints on (receipt, slip, validation, ...).",
    "slipPaper": "Slip paper status of a hybrid printer.",
    "lfcEvent": "Events of a liner-free label printer.",
    "lfcSeries": "Liner-free label printer series.",
    "portType": "Connection types to search, for [EpsonEpos.discover].",
    "deviceType": "Kinds of device to search for, for [EpsonEpos.discover].",
    "logPeriod": "How long the SDK keeps its log, for [EpsonEpos.setLogSettings].",
    "logOutput": "Where the SDK writes its log.",
    "logLevel": "How much the SDK logs.",
}


def write_dart(groups):
    lines = [HEADER_NOTE, "// ignore_for_file: constant_identifier_names", "",
             "/// The Epson ePOS2 SDK's constants, as Dart enums.",
             "///",
             "/// @docImport 'printer.dart';",
             "library;", ""]
    for dart_enum, key, entries in groups:
        if key not in GROUP_DOCS:
            raise SystemExit(f"no GROUP_DOCS entry for '{key}'")
        lines.append(f"/// {GROUP_DOCS[key]}")
        lines.append("///")
        lines.append(f"/// Mirrors the ePOS2 SDK's `{key}` constants; [sdkName] is each value's SDK name.")
        lines.append(f"enum {dart_enum} {{")
        for name, _, ios_name, _, dart_name in entries:
            lines.append(f"  /// SDK `{name}`." + (" Android only: the iOS SDK has no such constant." if ios_name is None else ""))
            lines.append(f"  {dart_name}('{name}'),")
        lines[-1] = lines[-1][:-1] + ";"
        lines += ["",
                  f"  const {dart_enum}(this.sdkName);",
                  "",
                  "  /// The SDK constant name, as both platforms' SDKs spell it.",
                  "  final String sdkName;",
                  "",
                  f"  /// The value for an SDK constant name, or null if unknown.",
                  f"  static {dart_enum}? fromSdkName(String? name) {{",
                  f"    for (final v in values) {{",
                  f"      if (v.sdkName == name) return v;",
                  f"    }}",
                  f"    return null;",
                  f"  }}",
                  "}", ""]
    os.makedirs(os.path.dirname(OUT_DART), exist_ok=True)
    open(OUT_DART, "w").write("\n".join(lines))


if __name__ == "__main__":
    main()
