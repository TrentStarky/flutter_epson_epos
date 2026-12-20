import Foundation
import libepos2

/// Converts between ePOS2 constant names (what crosses the platform channel) and this
/// platform's SDK values, using the tables in EposConstants.g.swift. Mirrors Android's Consts.kt.
enum Consts {
  private static let reverse: [String: [Int32: String]] = {
    var out: [String: [Int32: String]] = [:]
    for (group, byName) in EposConstants.groups {
      var map: [Int32: String] = [:]
      // Sorted, so a value shared by two names always resolves to the same one.
      for (name, value) in byName.sorted(by: { $0.key > $1.key }) { map[value] = name }
      out[group] = map
    }
    return out
  }()

  /// The SDK value for `name` in `group`. "VALUE_<n>" passes <n> through. Throws UNKNOWN_CONSTANT otherwise.
  static func value(_ group: String, _ name: String) throws -> Int32 {
    if let value = EposConstants.groups[group]?[name] { return value }
    if name.hasPrefix("VALUE_"), let raw = Int32(name.dropFirst("VALUE_".count)) { return raw }
    throw PigeonError(code: "UNKNOWN_CONSTANT", message: "'\(name)' is not a known \(group) constant.", details: nil)
  }

  /// Like `value(_:_:)`, but nil gives `defaultValue` (usually EPOS2_PARAM_DEFAULT).
  static func value(_ group: String, _ name: Any?, default defaultValue: Int32) throws -> Int32 {
    guard let name = name, !(name is NSNull) else { return defaultValue }
    return try value(group, "\(name)")
  }

  /// The name for an SDK value: its `group` name, "UNKNOWN", or "VALUE_<n>".
  static func name(_ group: String, _ value: Int32) -> String {
    if let name = reverse[group]?[value] { return name }
    return value == EPOS2_UNKNOWN ? "UNKNOWN" : "VALUE_\(value)"
  }

  static func series(_ name: String) throws -> Int32 {
    guard let value = EposConstants.groups["series"]?[name] else {
      throw PigeonError(
        code: "UNKNOWN_CONSTANT",
        message: "Unknown printer series '\(name)'. Pass a supported EpsonPrinterSeries (e.g. TM_T88).",
        details: nil)
    }
    return value
  }

  /// "ERR_PARAM", ...
  static func errorName(_ status: Int32) -> String { name("errorStatus", status) }

  /// "CODE_SUCCESS", ...
  static func codeName(_ code: Int32) -> String { name("callbackCode", code) }

  /// Throws a PlatformException-shaped error unless `status` is EPOS2_SUCCESS.
  static func check(_ status: Int32, _ message: ((Int32) -> String)? = nil) throws {
    guard status != v(EPOS2_SUCCESS) else { return }
    let code = errorName(status)
    throw PigeonError(code: code, message: message?(status) ?? "Epson SDK error \(code)", details: nil)
  }

  static func isSuccess(_ code: Int32) -> Bool { code == v(EPOS2_CODE_SUCCESS) }
}

// MARK: - SDK enum helpers

/// ePOS2 C enums import as RawRepresentable structs; the SDK's methods take Int32.
func v<T: RawRepresentable>(_ value: T) -> Int32 where T.RawValue: BinaryInteger {
  Int32(value.rawValue)
}

func v(_ value: Int32) -> Int32 { value }
