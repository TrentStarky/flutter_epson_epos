// Test-matrix harness: runs cases against real hardware and prints one `[matrix] {json}` line
// per case. tool/matrix_report.py turns saved runs into docs/TEST_MATRIX.md.
//
// Outcomes (only `pass` counts as proven success):
//   pass                 the call succeeded (and, for negative tests, failed with the expected code)
//   fail                 the call failed although Epson's manual says the model supports it
//   rejected             the call failed and the manual says the model doesn't support it
//   accepted_unsupported the call succeeded although the manual says the model doesn't support it
//   not_run              not attempted (reason in `detail`)
//
// A printed case also has an `expect` text: what should be on the paper. Paper checks are recorded
// separately (docs/test-results/paper-checks.json) after someone looks at the receipt.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class MatrixCase {
  MatrixCase(
    this.id,
    this.area,
    this.function,
    this.setting, {
    this.run,
    this.key,
    this.expect,
    this.expectError,
    this.notRun,
    this.onlyOn,
  });

  /// The platform ("android" or "ios") whose SDK alone has this API or value. Elsewhere a failure is
  /// recorded as `rejected_platform`, a success as `accepted_platform`; neither counts as a pass.
  final String? onlyOn;

  final String id;
  final String area;
  final String function;
  final String setting;

  /// The test; returns an optional detail (a value read back, a count, ...).
  final Future<String?> Function()? run;

  /// Key looked up in the model's support table, e.g. "addTextFont:FONT_D" or "addHLine".
  final String? key;

  /// What should be on the paper, for printed cases.
  final String? expect;

  /// For negative tests: the error code the call must fail with.
  final String? expectError;

  /// Why the case isn't run.
  final String? notRun;
}

/// What Epson's manual (ePOS SDK 2.39 user's manual, "Printer-specific Support Information" and the
/// API support table) says each model does NOT support. A model listed here supports every other key.
final unsupportedByModel = <String, Set<String>>{
  'TM_M30': {
    // API support table: '-' for TM-m30.
    'addHLine', 'addVLineBegin', 'addVLineEnd', 'addRotateBegin', 'addFeedPosition', 'addLayout',
    'requestPrintJobStatus', 'setPrinterSettingEx', 'verifyPassword',
    'forceRecover', 'forcePulse', 'forceStopSound', 'forceCommand', 'forceReset',
    // Restricted parameter values.
    'printerLang:MODEL_JAPANESE', 'printerLang:MODEL_THAI',
    'addTextLang:LANG_MULTI',
    'addTextFont:FONT_D', 'addTextFont:FONT_E',
    'addTextStyle:COLOR_NONE', 'addTextStyle:COLOR_2', 'addTextStyle:COLOR_3', 'addTextStyle:COLOR_4',
    'addImage:COLOR_NONE', 'addImage:COLOR_2', 'addImage:COLOR_3', 'addImage:COLOR_4', 'addImage:MODE_GRAY16',
    'addBarcode:BARCODE_CODE128_AUTO', 'addBarcode:FONT_D', 'addBarcode:FONT_E',
    'addSymbol:SYMBOL_QRCODE_MICRO',
    'addPageLine:LINE_THIN_DOUBLE', 'addPageLine:LINE_MEDIUM_DOUBLE', 'addPageLine:LINE_THICK_DOUBLE',
    'addPageRectangle:LINE_THIN_DOUBLE', 'addPageRectangle:LINE_MEDIUM_DOUBLE',
    'addPageRectangle:LINE_THICK_DOUBLE',
    'addCut:CUT_RESERVE', 'addCut:FULL_CUT_FEED', 'addCut:FULL_CUT_NO_FEED', 'addCut:FULL_CUT_RESERVE',
    for (final p in ['1', '2', '3', '4', '5', '6', '7', '8', '9', '10']) 'addSound:PATTERN_$p',
    'setPrinterSetting:SETTING_PAPERWIDTH_60_0', 'setPrinterSetting:SETTING_PAPERWIDTH_70_0',
    'setPrinterSetting:SETTING_PAPERWIDTH_76_0', 'setPrinterSetting:SETTING_PRINTDENSITY_DIP',
    for (final s in [11, 12, 13, 14, 15, 16, 17]) 'setPrinterSetting:SETTING_PRINTSPEED_$s',
  },
};

/// null: the manual says nothing for this model (no table entry).
bool? manualSupports(String? model, String? key) {
  if (key == null || model == null) return null;
  final unsupported = unsupportedByModel[model];
  if (unsupported == null) return null;
  final fn = key.split(':').first;
  return !(unsupported.contains(key) || unsupported.contains(fn));
}

class MatrixRunner {
  MatrixRunner({required this.model, required this.target, required this.runId});

  final String? model;
  final String target;
  final String runId;
  final results = <Map<String, Object?>>[];

  String get platform => Platform.operatingSystem;

  /// Only these case ids, from --dart-define=CASES=T35,F04 (empty: all).
  static const _onlyCases = String.fromEnvironment('CASES');

  Future<void> run(Iterable<MatrixCase> cases) async {
    final only = _onlyCases.isEmpty ? null : _onlyCases.split(',').toSet();
    for (final c in cases) {
      if (only != null && !only.contains(c.id)) continue;
      await runOne(c);
    }
  }

  Future<void> runOne(MatrixCase c) async {
    final manual = manualSupports(model, c.key);
    String outcome;
    String? detail;
    if (c.notRun != null || c.run == null) {
      outcome = 'not_run';
      detail = c.notRun;
    } else {
      try {
        detail = await c.run!();
        if (c.expectError != null) {
          outcome = 'fail';
          detail = 'expected ${c.expectError}, but the call succeeded${detail == null ? '' : ' ($detail)'}';
        } else if (c.onlyOn != null && c.onlyOn != platform) {
          outcome = 'accepted_platform';
        } else {
          outcome = manual == false ? 'accepted_unsupported' : 'pass';
        }
      } on PlatformException catch (e) {
        detail = '${e.code}: ${e.message}';
        if (c.expectError != null) {
          // Command errors arrive as INVALID_COMMAND with the SDK code in the message.
          final named = e.code == c.expectError || (e.message ?? '').contains('(${c.expectError})');
          outcome = named ? 'pass' : 'fail';
        } else {
          outcome = c.onlyOn != null && c.onlyOn != platform
              ? 'rejected_platform'
              : (manual == false ? 'rejected' : 'fail');
        }
      } catch (e) {
        detail = '$e'.split('\n').first;
        outcome = c.onlyOn != null && c.onlyOn != platform
            ? 'rejected_platform'
            : (manual == false ? 'rejected' : 'fail');
      }
    }
    final r = <String, Object?>{
      'run': runId,
      'platform': platform,
      'model': model,
      'target': target,
      'id': c.id,
      'area': c.area,
      'fn': c.function,
      'setting': c.setting,
      'outcome': outcome,
      if (c.onlyOn != null) 'onlyOn': c.onlyOn,
      'manual': manual,
      if (detail != null) 'detail': detail.length > 300 ? '${detail.substring(0, 300)}…' : detail,
      if (c.expect != null) 'expect': c.expect,
    };
    results.add(r);
    debugPrint('[matrix] ${jsonEncode(r)}');
  }

  int count(String outcome) => results.where((r) => r['outcome'] == outcome).length;

  String summary() => ['pass', 'fail', 'rejected', 'accepted_unsupported', 'not_run']
      .map((o) => '$o=${count(o)}')
      .join(' ');
}
