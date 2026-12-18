import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'enums.dart';
import 'helpers.dart';
import 'models.dart';

class EpsonEPOS {
  static const MethodChannel _channel = MethodChannel('epson_epos');

  static final EpsonEPOSHelper _eposHelper = EpsonEPOSHelper();

  static bool _isPrinterPlatformSupport({bool throwError = false}) {
    if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) return true;
    if (throwError) {
      throw PlatformException(
        code: "platformNotSupported",
        message: "Device not supported",
      );
    }
    return false;
  }

  Future<String> getPlatformVersion() async {
    return '0.1.0';
  }

  /// Searches for printers. Returns when [timeout] elapses (default 7s, 1s for
  /// USB) or when [onCancelDiscovery] is called, with whatever was found.
  static Future<List<EpsonPrinterModel>?> onDiscovery({
    EpsonEPOSPortType type = EpsonEPOSPortType.ALL,
    Duration? timeout,
  }) async {
    if (!_isPrinterPlatformSupport(throwError: true)) return null;
    String printType = _eposHelper.getPortType(type);
    final Map<String, dynamic> params = {
      "type": printType,
      if (timeout != null) "timeout": timeout.inMilliseconds,
    };
    String? rep = await _channel.invokeMethod('onDiscovery', params);
    if (rep == null) return [];

    final response = EpsonPrinterResponse.fromRawJson(rep);
    if (!response.success) {
      throw PlatformException(
        code: 'discoveryFailed',
        message: response.message ?? 'Discovery failed',
        details: rep,
      );
    }
    final List<dynamic> prs = response.content ?? const [];
    return prs.map((e) {
      final modelName = e['model'] ?? '';
      final modelSeries = _eposHelper.getSeries(modelName);
      return EpsonPrinterModel(
        ipAddress: e['ipAddress'],
        bdAddress: e['bdAddress'],
        macAddress: e['macAddress'],
        type: printType,
        model: modelName,
        series: modelSeries?.id,
        target: e['target'],
      );
    }).toList();
  }

  static Future<dynamic> onCancelDiscovery() async {
    return await _channel.invokeMethod('onCancelDiscovery', null);
  }

  static Future<dynamic> onPrint(
    EpsonPrinterModel printer,
    List<Map<String, dynamic>> commands,
  ) async {
    final Map<String, dynamic> params = {
      "type": printer.type,
      "series": printer.series,
      "commands": commands,
      "target": printer.target,
    };
    return await _channel.invokeMethod('onPrint', params);
  }

  static Future<dynamic> getPrinterSetting(EpsonPrinterModel printer) async {
    final Map<String, dynamic> params = {
      "type": printer.type,
      "series": printer.series,
      "target": printer.target,
    };
    return await _channel.invokeMethod('getPrinterSetting', params);
  }

  static Future<dynamic> setPrinterSetting(
    EpsonPrinterModel printer, {
    int? paperWidth,
    int? printDensity,
    int? printSpeed,
  }) async {
    final Map<String, dynamic> params = {
      "type": printer.type,
      "series": printer.series,
      "paper_width": paperWidth,
      "print_density": printDensity,
      "print_speed": printSpeed,
      "target": printer.target,
    };
    return await _channel.invokeMethod('setPrinterSetting', params);
  }
}
