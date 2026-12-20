// Every printer function and every value of every setting, as matrix cases.
//
// Each printed case is its own job: an ID line, the feature, then a reset of the text style, so one
// failure can't leak into the next case and the paper can be checked case by case.

import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:ui' as ui;

import 'package:epson_epos/epson_epos.dart';
import 'package:flutter/foundation.dart';

import 'harness.dart';

const c = EpsonPrintCommand();
typedef Cmds = List<Map<String, dynamic>>;

/// Shared state: the connected printer, reconnecting when a case needs a fresh connection.
class PrinterCtx {
  PrinterCtx(this.device);

  final EpsonDevice device;
  late EpsonPrinter printer;
  late Uint8List image;
  static const imageW = 256, imageH = 96;

  EpsonPrinterSeries get series => device.series!;

  Future<void> connect({EpsonPrinterLang lang = EpsonPrinterLang.ank, bool? buffer}) async {
    printer = await EpsonPrinter.connect(device.target,
        series: series, lang: lang, bufferDuringReconnect: buffer, timeout: const Duration(seconds: 15));
  }

  Future<void> disconnect() async {
    try {
      await printer.disconnect();
    } catch (_) {}
  }

  Future<void> reconnect({EpsonPrinterLang lang = EpsonPrinterLang.ank, bool? buffer}) async {
    await disconnect();
    await connect(lang: lang, buffer: buffer);
  }

  /// Reconnects unless the current connection answers a status request.
  Future<void> ensureConnected() async {
    try {
      if ((await printer.status()).connected == true) return;
    } catch (_) {}
    await reconnectAfterRestart(wait: Duration.zero, tries: 5);
  }

  /// After a setting change the printer restarts: wait until it's back and online.
  Future<void> reconnectAfterRestart({Duration wait = const Duration(seconds: 8), int tries = 20}) async {
    await disconnect();
    await Future<void>.delayed(wait);
    Object? last;
    for (var i = 0; i < tries; i++) {
      try {
        await connect();
        final s = await printer.status();
        if (s.online == true) return;
        last = 'offline: $s';
      } catch (e) {
        last = e;
      }
      await disconnect();
      await Future<void>.delayed(const Duration(seconds: 4));
    }
    throw StateError('printer did not come back after restarting: $last');
  }

  Cmds reset() => [
        c.addTextAlign(EpsonAlign.left),
        c.addTextSize(1, 1),
        c.addTextStyle(reverse: false, underline: false, bold: false),
        c.addTextFont(EpsonFont.a),
        c.addTextSmooth(false),
        c.addTextRotate(false),
        c.addLineSpace(30),
        c.addTextLang(EpsonTextLang.en),
      ];

  /// Prints [body] as one job, headed by its case id; throws if the printer reports a failure.
  Future<String?> job(String id, String title, Cmds body) async {
    final r = await printer.print(
      [...reset(), c.addText('$id $title\n'), ...body, c.addText('\n'), ...reset()],
      timeout: const Duration(seconds: 60),
    );
    return r.codeName;
  }
}

/// A 256x96 test image: a black-to-white gradient (shows halftoning) with a black circle.
Future<Uint8List> makeTestImage() async {
  final rec = ui.PictureRecorder();
  final canvas = ui.Canvas(rec);
  const w = PrinterCtx.imageW, h = PrinterCtx.imageH;
  canvas.drawRect(
    const ui.Rect.fromLTWH(0, 0, w * 1.0, h * 1.0),
    ui.Paint()
      ..shader = ui.Gradient.linear(
          ui.Offset.zero, const ui.Offset(w * 1.0, 0), [const ui.Color(0xFF000000), const ui.Color(0xFFFFFFFF)]),
  );
  canvas.drawCircle(const ui.Offset(w / 2, h / 2), h / 3, ui.Paint()..color = const ui.Color(0xFF000000));
  final img = await rec.endRecording().toImage(w, h);
  final png = await img.toByteData(format: ui.ImageByteFormat.png);
  return png!.buffer.asUint8List();
}

/// Builds ids "<prefix>01", "<prefix>02", ... in order.
class Ids {
  Ids(this.prefix);
  final String prefix;
  int _n = 0;
  String next() => '$prefix${(++_n).toString().padLeft(2, '0')}';

  /// Leaves [n] ids unused: cases removed from the catalog keep their numbers retired, so the ids
  /// printed on earlier receipts (and recorded in paper-checks.json) still mean the same case.
  void retire(int n) => _n += n;
}

// ---------------------------------------------------------------------------
// Discovery and SDK (run before connecting).

final _androidOnlyOption =
    Platform.isIOS ? 'Android-only option: iOS ignores it, so running it would prove nothing.' : null;

List<MatrixCase> discoveryCases(EpsonDevice device) {
  final id = Ids('D');
  Future<String?> find(EpsonPortType port, {EpsonDeviceType? type = EpsonDeviceType.printer, bool? nameFilter,
      bool bonded = false, bool usbName = false}) async {
    final found = await EpsonEpos.discover(
      portType: port,
      deviceType: type,
      timeout: const Duration(seconds: 5),
      epsonNameFilter: nameFilter,
      includeBondedDevices: bonded,
      usbDeviceName: usbName,
    );
    final hit = found.any((d) => d.target == device.target);
    return '${found.length} found; test printer ${hit ? 'found' : 'not found'}';
  }

  return [
    MatrixCase(id.next(), 'SDK', 'sdkVersion', '-', run: () async => EpsonEpos.sdkVersion()),
    MatrixCase(id.next(), 'SDK', 'setLogSettings', 'output=disable',
        run: () async {
          await EpsonEpos.setLogSettings(output: EpsonLogOutput.disable);
          return null;
        }),
    MatrixCase(id.next(), 'SDK', 'setLogSettings', 'output=storage period=temporary level=low',
        run: () async {
          await EpsonEpos.setLogSettings(output: EpsonLogOutput.storage, period: EpsonLogPeriod.temporary);
          await EpsonEpos.setLogSettings(output: EpsonLogOutput.disable);
          return null;
        }),
    MatrixCase(id.next(), 'SDK', 'setLogSettings', 'output=storage period=permanent',
        notRun: 'Writes a permanent log file to the phone; not needed to prove the call (temporary covers it).'),
    MatrixCase(id.next(), 'SDK', 'setLogSettings', 'output=tcp', notRun: 'Needs a log server listening on TCP.'),
    for (final port in EpsonPortType.values)
      MatrixCase(id.next(), 'Discovery', 'discover', 'portType=${port.sdkName}', run: () => find(port)),
    MatrixCase(id.next(), 'Discovery', 'discover', 'deviceType=TYPE_ALL',
        run: () => find(EpsonPortType.all, type: EpsonDeviceType.all)),
    MatrixCase(id.next(), 'Discovery', 'discover', 'epsonNameFilter=false (Android)',
        run: () => find(EpsonPortType.bluetooth, nameFilter: false), notRun: _androidOnlyOption),
    MatrixCase(id.next(), 'Discovery', 'discover', 'includeBondedDevices=true (Android)',
        run: () => find(EpsonPortType.bluetooth, bonded: true), notRun: _androidOnlyOption),
    MatrixCase(id.next(), 'Discovery', 'discover', 'usbDeviceName=true (Android)',
        run: () => find(EpsonPortType.usb, usbName: true), notRun: _androidOnlyOption),
    MatrixCase(id.next(), 'Discovery', 'stopDiscovery', '-', run: () async {
      await EpsonEpos.stopDiscovery();
      return null;
    }),
  ];
}

// ---------------------------------------------------------------------------
// Connection, status and information (no paper).

List<MatrixCase> infoCases(PrinterCtx ctx) {
  final id = Ids('C');
  EpsonPrinter p() => ctx.printer;
  return [
    MatrixCase(id.next(), 'Connection', 'connect', 'default options', run: () async {
      await ctx.reconnect();
      return null;
    }),
    MatrixCase(id.next(), 'Connection', 'connect', 'bufferDuringReconnect=true', run: () async {
      await ctx.reconnect(buffer: true);
      return null;
    }),
    MatrixCase(id.next(), 'Connection', 'connect', 'bufferDuringReconnect=false', run: () async {
      await ctx.reconnect(buffer: false);
      await ctx.reconnect();
      return null;
    }),
    MatrixCase(id.next(), 'Connection', 'isConnected', '-', run: () async {
      final v = await p().isConnected();
      if (v != true) throw StateError('isConnected returned $v');
      return '$v';
    }),
    MatrixCase(id.next(), 'Status', 'status', 'all fields', run: () async {
      final s = await p().status();
      if (s.connected != true) throw StateError('not connected: $s');
      return '$s';
    }),
    MatrixCase(id.next(), 'Info', 'admin', '-', run: () async => '"${await p().admin()}"'),
    MatrixCase(id.next(), 'Info', 'location', '-', run: () async => '"${await p().location()}"'),
    MatrixCase(id.next(), 'Info', 'information', '-', run: () async {
      final info = await p().information();
      if (info.isEmpty) throw StateError('empty');
      return 'keys ${info.keys.toList()}';
    }),
    MatrixCase(id.next(), 'Info', 'settings', 'paper width, density, speed', run: () async {
      final s = await p().settings();
      if (s.paperWidth == null || s.printDensity == null || s.printSpeed == null) {
        throw StateError('missing values: $s');
      }
      return 'width=${s.paperWidth!.sdkName} density=${s.printDensity!.sdkName} speed=${s.printSpeed!.sdkName}';
    }),
    MatrixCase(id.next(), 'Info', 'settingsEx', '-', key: 'getPrinterSettingEx', run: () async {
      final s = await p().settingsEx();
      if (s.isEmpty) throw StateError('empty');
      return 'keys ${s.keys.toList()}';
    }),
    for (final counter in EpsonMaintenanceCounter.values)
      MatrixCase(id.next(), 'Info', 'maintenanceCounter', counter.sdkName,
          key: 'getMaintenanceCounter:${counter.sdkName}',
          onlyOn: counter == EpsonMaintenanceCounter.other ? 'android' : null,
          run: () async => '${await p().maintenanceCounter(counter)}'),
    for (final counter in EpsonMaintenanceCounter.values)
      MatrixCase(id.next(), 'Info', 'resetMaintenanceCounter', counter.sdkName,
          notRun: 'Destructive: permanently erases the printer\'s lifetime counter.'),
    MatrixCase(id.next(), 'Info', 'networkStatus', '-',
        run: () async => '${await p().networkStatus()}',
        notRun: ctx.device.target.startsWith('TCP') ? null : 'Network printers only (this test uses Bluetooth).'),
    MatrixCase(id.next(), 'Info', 'printJobStatus', 'unknown job id', key: 'requestPrintJobStatus',
        run: () async => (await p().printJobStatus('epson-epos-matrix')).codeName),
    MatrixCase(id.next(), 'Info', 'verifyPassword', 'wrong password',
        key: 'verifyPassword', run: () async {
      await p().verifyPassword('wrong-password');
      return 'accepted a wrong password';
    }),
    MatrixCase(id.next(), 'Monitor', 'startMonitor / stopMonitor', 'default interval', run: () async {
      final events = <EpsonPrinterEventInfo>[];
      final sub = p().events.listen(events.add);
      await p().startMonitor();
      await Future<void>.delayed(const Duration(seconds: 3));
      await p().stopMonitor();
      await sub.cancel();
      if (events.isEmpty) throw StateError('no events while monitoring');
      return events.map((e) => e is EpsonStatusChanged ? e.eventName : '$e').join(', ');
    }),
    MatrixCase(id.next(), 'Monitor', 'startMonitor', 'interval=1s', key: 'interval', run: () async {
      await p().startMonitor(interval: const Duration(seconds: 1));
      await Future<void>.delayed(const Duration(seconds: 2));
      await p().stopMonitor();
      return null;
    }),
    MatrixCase(id.next(), 'Monitor', 'startMonitor', 'interval=60s', key: 'interval', run: () async {
      await p().startMonitor(interval: const Duration(seconds: 60));
      await p().stopMonitor();
      return null;
    }),
  ];
}

// ---------------------------------------------------------------------------
// Print commands.

const _langSample = {
  EpsonTextLang.en: 'Hello',
  EpsonTextLang.ja: 'こんにちは 日本語',
  EpsonTextLang.ko: '안녕하세요',
  EpsonTextLang.zhCn: '你好 简体中文',
  EpsonTextLang.zhTw: '你好 繁體中文',
  EpsonTextLang.th: 'สวัสดี',
  EpsonTextLang.vi: 'Xin chào Việt Nam',
  EpsonTextLang.multi: 'Hello こんにちは 你好',
};

const _barcodeData = {
  EpsonBarcodeType.upcA: '01234567890',
  EpsonBarcodeType.upcE: '04210000526',
  EpsonBarcodeType.ean13: '490123456789',
  EpsonBarcodeType.jan13: '490123456789',
  EpsonBarcodeType.ean8: '4901234',
  EpsonBarcodeType.jan8: '4901234',
  EpsonBarcodeType.code39: 'EPSON-39',
  EpsonBarcodeType.itf: '0123456789',
  EpsonBarcodeType.codabar: 'A0123456789A',
  EpsonBarcodeType.code93: 'EPSON93',
  EpsonBarcodeType.code128: '{BEpson128',
  EpsonBarcodeType.code128Auto: 'Epson128',
  EpsonBarcodeType.gs1128: '(01)04912345123459',
  EpsonBarcodeType.gs1DatabarOmnidirectional: '0491234512345',
  EpsonBarcodeType.gs1DatabarTruncated: '0491234512345',
  EpsonBarcodeType.gs1DatabarLimited: '0491234512345',
  EpsonBarcodeType.gs1DatabarExpanded: '(01)04912345123459(17)250101',
};

// MaxiCode modes 2/3 need a structured primary message (zip, country, service class) separated by GS;
// the SDK decodes the \x1d escapes itself.
const _symbolData = {
  EpsonSymbolType.pdf417Standard: 'EPSON PDF417',
  EpsonSymbolType.pdf417Truncated: 'EPSON PDF417',
  EpsonSymbolType.qrcodeModel1: 'https://epson.com',
  EpsonSymbolType.qrcodeModel2: 'https://epson.com',
  EpsonSymbolType.qrcodeMicro: '12345',
  EpsonSymbolType.maxicodeMode2: r'123456789\x1d840\x1d001\x1dEPSON',
  EpsonSymbolType.maxicodeMode3: r'ABC123\x1d826\x1d001\x1dEPSON',
  EpsonSymbolType.maxicodeMode4: 'EPSON MAXICODE',
  EpsonSymbolType.maxicodeMode5: 'EPSON MAXICODE',
  EpsonSymbolType.maxicodeMode6: 'EPSON MAXICODE',
  EpsonSymbolType.gs1DatabarStacked: '0491234512345',
  EpsonSymbolType.gs1DatabarStackedOmnidirectional: '0491234512345',
  EpsonSymbolType.gs1DatabarExpandedStacked: '(01)04912345123459(17)250101',
  EpsonSymbolType.azteccodeFullrange: 'EPSON AZTEC',
  EpsonSymbolType.azteccodeCompact: 'EPSON AZTEC',
  EpsonSymbolType.datamatrixSquare: 'EPSON DATAMATRIX',
  EpsonSymbolType.datamatrixRectangle8: 'EPSON DM',
  EpsonSymbolType.datamatrixRectangle12: 'EPSON DM',
  EpsonSymbolType.datamatrixRectangle16: 'EPSON DM',
};

List<MatrixCase> textCases(PrinterCtx ctx) {
  final id = Ids('T');
  MatrixCase pc(String fn, String setting, Cmds body, String expect, {String? key, String? expectError}) {
    final i = id.next();
    return MatrixCase(i, 'Text', fn, setting,
        key: key ?? fn, expect: expect, expectError: expectError, run: () => ctx.job(i, '$fn $setting', body));
  }

  return [
    pc('append', 'ASCII', [c.addText('The quick brown fox 0123456789\n')], 'the sentence, plain'),
    pc('append', 'Latin-1 accents', [c.addText('Café crème déjà vu ñ ü ß\n')], 'accented letters, not "?"'),
    pc('append', 'long line wraps', [c.addText('${'0123456789' * 10}\n')], '100 digits wrapped onto 2-3 lines'),
    pc('append', 'empty string', [c.addText('')], 'only the ID line'),
    pc('append', 'multi-line', [c.addText('line 1\nline 2\nline 3\n')], 'three lines'),
    for (final a in EpsonAlign.values)
      pc('addTextAlign', a.sdkName, [c.addTextAlign(a), c.addText('aligned ${a.name}\n')], 'text aligned ${a.name}',
          key: 'addTextAlign:${a.sdkName}'),
    ...() {
      id.retire(3); // T09-T11: the removed legacy alignment enum.
      return <MatrixCase>[];
    }(),
    for (final f in EpsonFont.values)
      pc('addTextFont', f.sdkName, [c.addTextFont(f), c.addText('Font ${f.sdkName} AaBbCc 123\n')],
          'text in ${f.sdkName}', key: 'addTextFont:${f.sdkName}'),
    for (final s in [true, false])
      pc('addTextSmooth', '$s', [c.addTextSize(4, 4), c.addTextSmooth(s), c.addText('Sm\n')],
          s ? 'large text with smooth edges' : 'large text with jagged edges', key: 'addTextSmooth'),
    for (var w = 1; w <= 8; w++)
      pc('addTextSize', 'width=$w height=1', [c.addTextSize(w, 1), c.addText('W$w\n')], 'text $w x wide',
          key: 'addTextSize'),
    for (var h = 1; h <= 8; h++)
      pc('addTextSize', 'width=1 height=$h', [c.addTextSize(1, h), c.addText('H$h\n')], 'text $h x tall',
          key: 'addTextSize'),
    pc('addTextSize', 'width=9 (invalid)', [c.addTextSize(9, 1), c.addText('X\n')], 'nothing (rejected)',
        expectError: 'ERR_PARAM'),
    pc('addTextStyle', 'reverse=true', [c.addTextStyle(reverse: true), c.addText(' reversed \n')],
        'white text on black', key: 'addTextStyle'),
    pc('addTextStyle', 'underline=true', [c.addTextStyle(underline: true), c.addText('underlined\n')],
        'underlined text', key: 'addTextStyle'),
    pc('addTextStyle', 'bold=true', [c.addTextStyle(bold: true), c.addText('bold text\n')], 'bold text',
        key: 'addTextStyle'),
    pc('addTextStyle', 'all true', [c.addTextStyle(reverse: true, underline: true, bold: true), c.addText(' all \n')],
        'reversed, underlined, bold', key: 'addTextStyle'),
    pc('addTextStyle', 'all omitted (null args)', [c.addTextStyle(bold: true), c.addTextStyle(), c.addText('back to normal?\n')],
        'normal text (a null attribute resets to its default)', key: 'addTextStyle'),
    pc('addTextStyle', 'all false', [c.addTextStyle(bold: true), c.addTextStyle(reverse: false, underline: false, bold: false),
      c.addText('normal\n')], 'normal text', key: 'addTextStyle'),
    for (final col in EpsonColor.values)
      pc('addTextStyle', 'color=${col.sdkName}', [c.addTextStyle(color: col), c.addText('colour ${col.sdkName}\n')],
          'text in ${col.sdkName}', key: 'addTextStyle:${col.sdkName}'),
    for (final l in EpsonTextLang.values)
      pc('addTextLang', l.sdkName, [c.addTextLang(l), c.addText('${_langSample[l]}\n')],
          '"${_langSample[l]}" readable', key: 'addTextLang:${l.sdkName}'),
    for (final r in [true, false])
      pc('addTextRotate', '$r', [c.addTextRotate(r), c.addText('Rotated $r\n')],
          r ? 'text upside down' : 'text upright', key: 'addTextRotate'),
    for (final s in [0, 30, 100, 255])
      pc('addLineSpace', '$s', [c.addLineSpace(s), c.addText('line A\nline B\n')], 'line gap $s dots',
          key: 'addLineSpace'),
    for (final x in [0, 100, 400])
      pc('addHPosition', '$x', [c.addHPosition(x), c.addText('at x=$x\n')], 'text starts $x dots in',
          key: 'addHPosition'),
  ];
}

List<MatrixCase> feedCutCases(PrinterCtx ctx) {
  final id = Ids('F');
  MatrixCase pc(String fn, String setting, Cmds body, String expect, {String? key, String? expectError}) {
    final i = id.next();
    return MatrixCase(i, 'Feed & cut', fn, setting,
        key: key ?? fn, expect: expect, expectError: expectError, run: () => ctx.job(i, '$fn $setting', body));
  }

  return [
    for (final n in [0, 1, 5])
      pc('addFeedLine', '$n', [c.addText('before'), c.addFeedLine(n), c.addText('after\n')], '$n blank lines',
          key: 'addFeedLine'),
    pc('addFeedLine', '256 (invalid)', [c.addFeedLine(256)], 'nothing (rejected)', expectError: 'ERR_PARAM'),
    for (final n in [0, 30, 120])
      pc('addFeedUnit', '$n', [c.addText('before\n'), c.addFeedUnit(n), c.addText('after\n')], '$n dots gap',
          key: 'addFeedUnit'),
    for (final p in EpsonFeedPosition.values)
      pc('addFeedPosition', p.sdkName, [c.addFeedPosition(p)], 'label paper only', key: 'addFeedPosition'),
    for (final t in EpsonCutType.values)
      pc('addCut', t.sdkName, [c.addText('cut ${t.sdkName} below\n'), c.addCut(t)], 'paper cut (${t.sdkName})',
          key: 'addCut:${t.sdkName}'),
    ...() {
      id.retire(3); // F18-F20: the removed legacy cut enum.
      return <MatrixCase>[];
    }(),
    pc('addLayout', 'LAYOUT_RECEIPT width=800', [c.addLayout(EpsonLayoutType.receipt, width: 800)],
        'no visible change', key: 'addLayout'),
    for (final t in [EpsonLayoutType.receiptBm, EpsonLayoutType.label, EpsonLayoutType.labelBm])
      MatrixCase(id.next(), 'Feed & cut', 'addLayout', t.sdkName, key: 'addLayout',
          notRun: 'Needs label or black-mark paper (the TM-m30 has neither; the manual lists addLayout as unsupported).'),
  ];
}

List<MatrixCase> graphicsCases(PrinterCtx ctx) {
  final id = Ids('G');
  Map<String, dynamic> img({EpsonColor? color, EpsonImageMode? mode, EpsonHalftone? halftone, double? brightness,
          EpsonCompress? compress, int x = 0, int y = 0, int? w, int? h}) =>
      c.addImage(ctx.image,
          width: w ?? PrinterCtx.imageW, height: h ?? PrinterCtx.imageH, x: x, y: y,
          color: color, mode: mode, halftone: halftone, brightness: brightness, compress: compress);
  MatrixCase pc(String fn, String setting, Cmds Function() body, String expect, {String? key}) {
    final i = id.next();
    return MatrixCase(i, 'Image & logo', fn, setting,
        key: key ?? fn, expect: expect, run: () => ctx.job(i, '$fn $setting', body()));
  }

  return [
    pc('addImage', 'defaults', () => [img()], 'gradient with a black circle'),
    for (final m in EpsonImageMode.values)
      pc('addImage', 'mode=${m.sdkName}', () => [img(mode: m)], 'image, ${m.sdkName}', key: 'addImage:${m.sdkName}'),
    for (final h in EpsonHalftone.values)
      pc('addImage', 'halftone=${h.sdkName}', () => [img(halftone: h)], 'gradient shaded by ${h.sdkName}',
          key: 'addImage:${h.sdkName}'),
    for (final b in [0.1, 1.0, 10.0])
      pc('addImage', 'brightness=$b', () => [img(brightness: b)],
          b < 1 ? 'mostly black' : (b > 1 ? 'mostly white' : 'normal'), key: 'addImage'),
    for (final cp in EpsonCompress.values)
      pc('addImage', 'compress=${cp.sdkName}', () => [img(compress: cp)], 'same image', key: 'addImage:${cp.sdkName}'),
    for (final col in EpsonColor.values)
      pc('addImage', 'color=${col.sdkName}', () => [img(color: col)], 'image in ${col.sdkName}',
          key: 'addImage:${col.sdkName}'),
    pc('addImage', 'crop x=64 y=16 128x64', () => [img(x: 64, y: 16, w: 128, h: 64)],
        'middle part only (circle cropped)', key: 'addImage'),
    pc('addLogo', 'key1=32 key2=32', () => [c.addLogo(32, 32)], 'stored logo (blank if none is stored)'),
    // Only TM-U220/U330 take a one-key logo; on other models the SDK rejects the missing key2.
    MatrixCase(id.next(), 'Image & logo', 'addLogo', 'key1=48 only (TM-U220/U330 form)', key: 'addLogo',
        expect: 'nothing (rejected)', expectError: 'ERR_PARAM',
        run: () => ctx.job('G21', 'addLogo key1 only', [c.addLogo(48)])),
  ];
}

List<MatrixCase> barcodeCases(PrinterCtx ctx) {
  final id = Ids('B');
  MatrixCase pc(String setting, Map<String, dynamic> cmd, String expect, {String? key, String? expectError}) {
    final i = id.next();
    return MatrixCase(i, 'Barcode', 'addBarcode', setting,
        key: key ?? 'addBarcode', expect: expect, expectError: expectError,
        run: () => ctx.job(i, 'addBarcode $setting', [c.addTextAlign(EpsonAlign.center), cmd]));
  }

  const ean = '490123456789';
  return [
    for (final t in EpsonBarcodeType.values)
      pc('type=${t.sdkName}', c.addBarcode(_barcodeData[t]!, t, hri: EpsonHri.below),
          '${t.sdkName} barcode with "${_barcodeData[t]}" below', key: 'addBarcode:${t.sdkName}'),
    for (final h in EpsonHri.values)
      pc('hri=${h.sdkName}', c.addBarcode(ean, EpsonBarcodeType.ean13, hri: h), 'EAN-13, digits ${h.name}',
          key: 'addBarcode:${h.sdkName}'),
    for (final f in EpsonFont.values)
      pc('font=${f.sdkName}', c.addBarcode(ean, EpsonBarcodeType.ean13, hri: EpsonHri.below, font: f),
          'EAN-13, digits in ${f.sdkName}', key: 'addBarcode:${f.sdkName}'),
    for (var w = 2; w <= 6; w++)
      pc('width=$w', c.addBarcode(ean, EpsonBarcodeType.ean13, width: w), 'EAN-13 at module width $w',
          key: 'addBarcode'),
    for (final h in [1, 50, 162, 255])
      pc('height=$h', c.addBarcode(ean, EpsonBarcodeType.ean13, height: h), 'EAN-13 $h dots tall', key: 'addBarcode'),
    pc('width=7 (invalid)', c.addBarcode(ean, EpsonBarcodeType.ean13, width: 7), 'nothing (rejected)',
        expectError: 'ERR_PARAM'),
    pc('invalid data for type', c.addBarcode('ABC', EpsonBarcodeType.ean13), 'no barcode (the SDK skips bad data)',
        key: 'addBarcode'),
  ];
}

List<MatrixCase> symbolCases(PrinterCtx ctx) {
  final id = Ids('S');
  MatrixCase pc(String setting, Map<String, dynamic> cmd, String expect, {String? key, String? expectError}) {
    final i = id.next();
    return MatrixCase(i, '2D code', 'addSymbol', setting,
        key: key ?? 'addSymbol', expect: expect, expectError: expectError,
        run: () => ctx.job(i, 'addSymbol $setting', [c.addTextAlign(EpsonAlign.center), cmd]));
  }

  Map<String, dynamic> sym(EpsonSymbolType t,
          {EpsonSymbolLevel? level, int? aztec, int? width, int? height, int? size}) =>
      c.addSymbol(_symbolData[t]!, t, level: level, aztecLevelPercent: aztec, width: width, height: height, size: size);
  const pdf = [EpsonSymbolLevel.level0, EpsonSymbolLevel.level1, EpsonSymbolLevel.level2, EpsonSymbolLevel.level3,
    EpsonSymbolLevel.level4, EpsonSymbolLevel.level5, EpsonSymbolLevel.level6, EpsonSymbolLevel.level7,
    EpsonSymbolLevel.level8];
  const qr = [EpsonSymbolLevel.levelL, EpsonSymbolLevel.levelM, EpsonSymbolLevel.levelQ, EpsonSymbolLevel.levelH];
  return [
    for (final t in EpsonSymbolType.values)
      pc('type=${t.sdkName} (defaults)', sym(t), '${t.sdkName} symbol', key: 'addSymbol:${t.sdkName}'),
    for (final l in pdf)
      pc('PDF417 level=${l.sdkName}', sym(EpsonSymbolType.pdf417Standard, level: l), 'PDF417',
          key: 'addSymbol:${l.sdkName}'),
    for (final l in qr)
      pc('QR level=${l.sdkName}', sym(EpsonSymbolType.qrcodeModel2, level: l), 'QR code (denser at higher levels)',
          key: 'addSymbol:${l.sdkName}'),
    for (final p in [5, 23, 95])
      pc('Aztec level=$p%', sym(EpsonSymbolType.azteccodeFullrange, aztec: p), 'Aztec code', key: 'addSymbol'),
    for (final w in [3, 8, 16])
      pc('QR width=$w', sym(EpsonSymbolType.qrcodeModel2, width: w), 'QR, module size $w', key: 'addSymbol'),
    pc('QR width=17 (invalid)', sym(EpsonSymbolType.qrcodeModel2, width: 17), 'default-size QR or rejected',
        key: 'addSymbol'),
    for (final w in [2, 8])
      pc('PDF417 width=$w', sym(EpsonSymbolType.pdf417Standard, width: w), 'PDF417, module width $w',
          key: 'addSymbol'),
    for (final h in [2, 8])
      pc('PDF417 height=$h', sym(EpsonSymbolType.pdf417Standard, height: h), 'PDF417, row height x$h',
          key: 'addSymbol'),
    for (final s in [0, 5])
      pc('PDF417 size=$s', sym(EpsonSymbolType.pdf417Standard, size: s), 'PDF417, $s codewords per row (0 = auto)',
          key: 'addSymbol'),
    for (final s in [0, 300])
      pc('DataBar Expanded Stacked size=$s', sym(EpsonSymbolType.gs1DatabarExpandedStacked, size: s),
          'stacked DataBar, max width $s (0 = auto)', key: 'addSymbol'),
    for (final w in [2, 16])
      pc('DataMatrix width=$w', sym(EpsonSymbolType.datamatrixSquare, width: w), 'DataMatrix, module $w',
          key: 'addSymbol'),
    for (final w in [2, 16])
      pc('Aztec width=$w', sym(EpsonSymbolType.azteccodeFullrange, width: w), 'Aztec, module $w', key: 'addSymbol'),
    for (final w in [2, 8])
      pc('DataBar Stacked width=$w', sym(EpsonSymbolType.gs1DatabarStacked, width: w), 'stacked DataBar, module $w',
          key: 'addSymbol'),
  ];
}

List<MatrixCase> pageCases(PrinterCtx ctx) {
  final id = Ids('P');
  Cmds page(Cmds inner, {EpsonDirection? dir}) => [
        c.addPageBegin(),
        c.addPageArea(0, 0, 500, 200),
        if (dir != null) c.addPageDirection(dir),
        c.addPagePosition(20, 40),
        ...inner,
        c.addPageEnd(),
      ];
  MatrixCase pc(String fn, String setting, Cmds body, String expect, {String? key}) {
    final i = id.next();
    return MatrixCase(i, 'Page mode', fn, setting,
        key: key ?? fn, expect: expect, run: () => ctx.job(i, '$fn $setting', body));
  }

  return [
    pc('addPageBegin/Area/Position/End', 'text', page([c.addText('Page mode text\n')]), 'text in a 500x200 area'),
    for (final d in EpsonDirection.values)
      pc('addPageDirection', d.sdkName, page([c.addText('Direction ${d.name}\n')], dir: d),
          'text running ${d.name}', key: 'addPageDirection'),
    for (final s in EpsonLineStyle.values)
      pc('addPageLine', s.sdkName, page([c.addPageLine(20, 100, 480, 100, style: s)]), '${s.name} horizontal line',
          key: 'addPageLine:${s.sdkName}'),
    for (final s in EpsonLineStyle.values)
      pc('addPageRectangle', s.sdkName, page([c.addPageRectangle(20, 20, 480, 180, style: s)]), '${s.name} rectangle',
          key: 'addPageRectangle:${s.sdkName}'),
    pc('addRotateBegin/End', '-', [c.addRotateBegin(), c.addText('rotated block\n'), c.addRotateEnd()],
        'text rotated 90°', key: 'addRotateBegin'),
    for (final s in EpsonLineStyle.values)
      pc('addHLine', s.sdkName, [c.addHLine(0, 500, style: s), c.addText('\n')], '${s.name} ruled line',
          key: 'addHLine'),
    for (final s in EpsonLineStyle.values)
      pc('addVLineBegin/End', s.sdkName,
          [c.addVLineBegin(100, lineId: 'v1', style: s), c.addText('a\nb\nc\n'), c.addVLineEnd('v1')],
          '${s.name} vertical line beside 3 lines', key: 'addVLineBegin'),
  ];
}

List<MatrixCase> hardwareCases(PrinterCtx ctx) {
  final id = Ids('H');
  MatrixCase pc(String fn, String setting, Cmds body, String expect, {String? key}) {
    final i = id.next();
    return MatrixCase(i, 'Drawer, buzzer, raw', fn, setting,
        key: key ?? fn, expect: expect, run: () => ctx.job(i, '$fn $setting', body));
  }

  return [
    pc('addPulse', 'defaults', [c.addPulse()], 'drawer kicks (if one is attached)'),
    for (final d in EpsonDrawer.values)
      for (final t in EpsonPulse.values)
        pc('addPulse', '${d.sdkName} ${t.sdkName}', [c.addPulse(drawer: d, time: t)], 'drawer kicks (if attached)'),
    pc('addSound', 'defaults', [c.addSound()], 'buzzer sounds (if fitted)'),
    for (final s in EpsonSoundPattern.values)
      pc('addSound', 'pattern=${s.sdkName}', [c.addSound(pattern: s, repeat: 1)], 'buzzer pattern (if fitted)',
          key: 'addSound:${s.sdkName}'),
    pc('addSound', 'repeat=2 cycle=1000', [c.addSound(pattern: EpsonSoundPattern.patternA, repeat: 2, cycle: 1000)],
        'buzzer twice (if fitted)', key: 'addSound:PATTERN_A'),
    pc('rawData', 'ESC @ + text', [c.addCommand(Uint8List.fromList([0x1b, 0x40, ...utf8.encode('RAW BYTES OK\n')]))],
        '"RAW BYTES OK"', key: 'addCommand'),
  ];
}

List<MatrixCase> languageCases(PrinterCtx ctx) {
  final id = Ids('L');
  const sample = {
    EpsonPrinterLang.ank: ('ANK', EpsonTextLang.en, 'Hello'),
    EpsonPrinterLang.japanese: ('Japanese', EpsonTextLang.ja, 'こんにちは'),
    EpsonPrinterLang.chinese: ('Simplified Chinese', EpsonTextLang.zhCn, '你好'),
    EpsonPrinterLang.taiwan: ('Traditional Chinese', EpsonTextLang.zhTw, '你好'),
    EpsonPrinterLang.korean: ('Korean', EpsonTextLang.ko, '안녕하세요'),
    EpsonPrinterLang.thai: ('Thai', EpsonTextLang.th, 'สวัสดี'),
    EpsonPrinterLang.southasia: ('South Asia', EpsonTextLang.vi, 'Xin chào'),
  };
  return [
    for (final l in EpsonPrinterLang.values)
      () {
        final i = id.next();
        final (name, textLang, text) = sample[l]!;
        return MatrixCase(i, 'Printer language', 'connect(lang:)', l.sdkName,
            key: 'printerLang:${l.sdkName}', expect: '$name model: "$text" readable', run: () async {
          Object? error;
          String? result;
          try {
            await ctx.reconnect(lang: l);
            result = await ctx.job(i, 'lang ${l.sdkName}', [c.addTextLang(textLang), c.addText('$text\n')]);
          } catch (e) {
            error = e;
          }
          // Back to ANK for the next case; a failure here is reported, not hidden.
          try {
            await ctx.reconnectAfterRestart(wait: const Duration(seconds: 1), tries: 5);
          } catch (e) {
            debugPrint('[matrix-note] $i: reconnecting with ANK failed: $e');
          }
          if (error != null) throw error;
          return result;
        });
      }(),
  ];
}

List<MatrixCase> controlCases(PrinterCtx ctx) {
  final id = Ids('M');
  EpsonPrinter p() => ctx.printer;
  return [
    () {
      final i = id.next();
      return MatrixCase(i, 'Transactions', 'beginTransaction / endTransaction', '2 jobs',
          expect: 'two lines, "$i job 1" and "$i job 2"', run: () async {
        await p().transaction(() async {
          await p().print([c.addText('$i job 1\n')]);
          await p().print([c.addText('$i job 2\n'), c.addCut(EpsonCutType.cutFeed)]);
        });
        return null;
      });
    }(),
    MatrixCase(id.next(), 'Force', 'forceRecover', '-', key: 'forceRecover', run: () async {
      await p().forceRecover(timeout: const Duration(seconds: 10));
      return null;
    }),
    MatrixCase(id.next(), 'Force', 'forcePulse', 'drawer 2-pin 100ms', key: 'forcePulse', run: () async {
      await p().forcePulse(timeout: const Duration(seconds: 10));
      return null;
    }),
    MatrixCase(id.next(), 'Force', 'forceStopSound', '-', key: 'forceStopSound', run: () async {
      await p().forceStopSound(timeout: const Duration(seconds: 10));
      return null;
    }),
    MatrixCase(id.next(), 'Force', 'forceCommand', 'ESC @', key: 'forceCommand', run: () async {
      await p().forceCommand(Uint8List.fromList([0x1b, 0x40]), timeout: const Duration(seconds: 10));
      return null;
    }),
    MatrixCase(id.next(), 'Force', 'forceReset', '-', key: 'forceReset', run: () async {
      await p().forceReset(timeout: const Duration(seconds: 10));
      return null;
    }),
  ];
}

// ---------------------------------------------------------------------------
// Settings that persist in the printer: every value, read back, then the original restored.
// Each accepted change restarts the printer.

List<MatrixCase> settingsWriteCases(PrinterCtx ctx, {required bool enabled}) {
  final id = Ids('W');
  const why = 'Opt-in (--dart-define=WRITE_SETTINGS=true): each change restarts the printer.';
  MatrixCase write(String setting, String sdkName, Future<void> Function() set, bool Function(EpsonPrinterSettings) ok) {
    return MatrixCase(id.next(), 'Printer settings', 'setSettings', setting,
        key: 'setPrinterSetting:$sdkName', notRun: enabled ? null : why, run: () async {
      await set();
      await ctx.reconnectAfterRestart();
      final now = await ctx.printer.settings();
      final got = 'width=${now.paperWidth?.sdkName} density=${now.printDensity?.sdkName} speed=${now.printSpeed?.sdkName}';
      if (!ok(now)) throw StateError('read back $got');
      return 'read back $got';
    });
  }

  const t = Duration(seconds: 30);
  return [
    for (final w in EpsonPaperWidth.values)
      write('paperWidth=${w.sdkName}', w.sdkName, () => ctx.printer.setSettings(paperWidth: w, timeout: t),
          (s) => s.paperWidth == w),
    for (final d in EpsonPrintDensity.values)
      write('printDensity=${d.sdkName}', d.sdkName, () => ctx.printer.setSettings(printDensity: d, timeout: t),
          (s) => s.printDensity == d),
    for (final s in EpsonPrintSpeed.values)
      write('printSpeed=${s.sdkName}', s.sdkName, () => ctx.printer.setSettings(printSpeed: s, timeout: t),
          (x) => x.printSpeed == s),
    MatrixCase(id.next(), 'Printer settings', 'setSettingsEx', 'unchanged JSON from settingsEx',
        key: 'setPrinterSettingEx', notRun: enabled ? null : why, run: () async {
      final json = await ctx.printer.settingsEx();
      await ctx.printer.setSettingsEx(json, timeout: t);
      await ctx.reconnectAfterRestart();
      return null;
    }),
  ];
}

// ---------------------------------------------------------------------------
// Devices that aren't connected: listed so the matrix shows them as untested.

List<MatrixCase> otherDeviceCases() {
  final id = Ids('O');
  const devices = {
    'Line display': ['connect', 'show', 'initialize', 'createWindow', 'destroyWindow', 'setCurrentWindow',
      'clearCurrentWindow', 'setCursorPosition', 'moveCursor', 'setCursorType', 'text', 'reverseText', 'marqueeText',
      'setBlink', 'setBrightness', 'showClock', 'rawData', 'createScreen', 'createScreenCustom', 'backgroundColor',
      'startSlideShow', 'stopSlideShow', 'symbol', 'downloadImage', 'registerDownloadImage', 'nvImage', 'clearImage',
      'clearSymbol', 'createTextArea', 'destroyTextArea', 'setCurrentTextArea', 'clearCurrentTextArea'],
    'Barcode scanner': ['connect', 'scans'],
    'Card reader (MSR)': ['connect', 'swipes'],
    'Cash changer': ['connect', 'readCashCount', 'beginDeposit', 'pauseDeposit', 'restartDeposit', 'endDeposit',
      'dispenseChange', 'dispenseCash', 'collectCash', 'openDrawer', 'sendCommand', 'sendDirectIO', 'setCountMode',
      'setLeftCash', 'oposError', 'drawer-opened event'],
    'Payment terminal (CAT)': ['connect', 'authorizeSales', 'authorizeVoid', 'authorizeRefund', 'authorizeCompletion',
      'cashDeposit', 'accessDailyLog', 'sendDirectIO', 'checkConnection', 'checkCard', 'clearOutput', 'scanCode',
      'scanData', 'setTrainingMode', 'trainingMode', 'setTimeout', 'oposError', 'late-result event'],
    'Hybrid printer': ['connect', 'print', 'status', 'selectPaperType', 'waitInsertion', 'cancelInsertion',
      'ejectPaper', 'readMicr', 'cleanMicrReader', 'setWaitTime', 'setMode40Cpl', 'monitor/transactions/force'],
    'LFC label printer': ['connect', 'print', 'status', 'label-printed event', 'monitor'],
  };
  return [
    for (final MapEntry(key: device, value: fns) in devices.entries)
      for (final fn in fns)
        MatrixCase(id.next(), device, fn, '-', notRun: 'No $device connected.'),
  ];
}
