import Flutter
import UIKit
import libepos2

/// Registers the Pigeon host API (`EposApi`), which serves every call from Dart.
///
/// The public class must not expose SDK types: they would end up in the generated
/// `-Swift.h`, which can't import the SDK header.
public class EpsonEposPlugin: NSObject, FlutterPlugin {
  private let api = EposApi()

  public static func register(with registrar: FlutterPluginRegistrar) {
    let instance = EpsonEposPlugin()
    EposHostApiSetup.setUp(binaryMessenger: registrar.messenger(), api: instance.api)
    registrar.publish(instance)
    #if DEBUG
    Epos2Log.setLogSettings(
      v(EPOS2_PERIOD_TEMPORARY), output: v(EPOS2_OUTPUT_STORAGE), ipAddress: nil,
      port: 0, logSize: 1, logLevel: v(EPOS2_LOGLEVEL_LOW))
    #endif
  }

  public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
    EposHostApiSetup.setUp(binaryMessenger: registrar.messenger(), api: nil)
    api.dispose()
  }
}
