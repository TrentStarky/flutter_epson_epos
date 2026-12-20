import Flutter
import UIKit
import libepos2

/// Applies print commands (maps built by the Dart `EpsonPrintCommand`) to a printer's
/// command buffer. Mirrors Android's CommandApplier.kt: enum arguments are ePOS2
/// constant names; a missing optional argument means the SDK default.
///
/// Throws PigeonError("INVALID_COMMAND") for an unknown command or a bad argument, so
/// a job never prints half-built.
final class CommandApplier {
  private let printer: Epos2CommonPrinter
  /// `addVLineBegin` returns an SDK line id; Dart refers to lines by its own key.
  private var vLines: [String: Int32] = [:]

  init(_ printer: Epos2CommonPrinter) { self.printer = printer }

  func applyAll(_ commands: [[String: Any?]]) throws {
    for (i, command) in commands.enumerated() {
      let id = command["id"] as? String ?? "?"
      do {
        let status = try apply(command.withoutNulls)
        if status != v(EPOS2_SUCCESS) {
          throw PigeonError(
            code: "INVALID_COMMAND",
            message: "Command \(i) (\(id)) was rejected by the printer SDK (\(Consts.errorName(status))).",
            details: nil)
        }
      } catch let error as PigeonError where ["INVALID_COMMAND", "UNKNOWN_CONSTANT", "UNSUPPORTED"].contains(error.code) {
        throw error
      } catch {
        throw PigeonError(code: "INVALID_COMMAND", message: "Command \(i) (\(id)) is invalid: \(error)", details: nil)
      }
    }
  }

  private struct Invalid: Error, CustomStringConvertible { let description: String }

  private func apply(_ c: [String: Any]) throws -> Int32 {
    let p = printer
    let d = EPOS2_PARAM_DEFAULT
    func int(_ key: String, _ fallback: Int) -> Int { (c[key] as? NSNumber)?.intValue ?? fallback }
    func i32(_ key: String, _ fallback: Int32) -> Int32 { (c[key] as? NSNumber)?.int32Value ?? fallback }
    func const(_ group: String, _ key: String, _ fallback: Int32 = EPOS2_PARAM_DEFAULT) throws -> Int32 {
      try Consts.value(group, c[key], default: fallback)
    }
    func required(_ key: String) throws -> String {
      guard let value = c[key] else { throw Invalid(description: "missing '\(key)'") }
      return "\(value)"
    }
    func bool(_ key: String) throws -> Int32 {
      switch c[key] {
      case nil: return EPOS2_PARAM_DEFAULT
      case let b as Bool: return b ? EPOS2_TRUE : EPOS2_FALSE
      case let other?: throw Invalid(description: "expected a bool, got \(other)")
      }
    }
    let defaultInt = Int(d)
    let unspecified = Int(EPOS2_PARAM_UNSPECIFIED)
    /// Ruled lines and layout exist only on receipt printers (not hybrid or LFC).
    func receipt() throws -> Epos2Printer {
      guard let r = p as? Epos2Printer else {
        throw PigeonError(code: "UNSUPPORTED", message: "\(c["id"] ?? "?") is only supported by receipt printers.", details: nil)
      }
      return r
    }

    guard let id = c["id"] as? String else { throw Invalid(description: "missing id") }
    switch id {
    // --- text ---
    case "appendText", "addText":
      return p.addText(c["value"].map { "\($0)" } ?? "")
    case "addTextAlign": return p.addTextAlign(try const("align", "value"))
    case "addTextFont": return p.addTextFont(try const("font", "value"))
    case "addTextSmooth": return p.addTextSmooth(try bool("value"))
    case "addTextSize": return p.addTextSize(int("width", defaultInt), height: int("height", defaultInt))
    case "addTextStyle":
      return p.addTextStyle(try bool("reverse"), ul: try bool("ul"), em: try bool("em"), color: try const("color", "color"))
    case "addTextLang": return p.addTextLang(try const("textLang", "value"))
    case "addTextRotate": return p.addTextRotate(try bool("value"))
    case "addLineSpace": return p.addLineSpace(int("value", defaultInt))
    case "addHPosition": return p.addHPosition(int("value", defaultInt))
    // --- paper feed and cut ---
    case "addFeedLine": return p.addFeedLine(int("value", defaultInt))
    case "addFeedUnit": return p.addFeedUnit(int("value", defaultInt))
    case "addFeedPosition": return p.addFeedPosition(try const("feedPosition", "value"))
    case "addCut": return p.addCut(try const("cut", "value"))
    // --- graphics ---
    case "addImage":
      guard let b64 = c["value"] as? String,
            let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters),
            let image = UIImage(data: data) else { throw Invalid(description: "could not decode the image") }
      return p.add(
        image, x: int("posX", 0), y: int("posY", 0),
        width: int("width", Int(image.size.width * image.scale)),
        height: int("height", Int(image.size.height * image.scale)),
        color: try const("color", "color", v(EPOS2_COLOR_1)),
        mode: try const("imageMode", "mode", v(EPOS2_MODE_MONO)),
        halftone: try const("halftone", "halftone", v(EPOS2_HALFTONE_DITHER)),
        brightness: (c["brightness"] as? NSNumber)?.doubleValue ?? 1.0,
        compress: try const("compress", "compress", v(EPOS2_COMPRESS_AUTO)))
    case "addLogo": return p.addLogo(int("key1", defaultInt), key2: int("key2", defaultInt))
    case "addBarcode":
      return p.addBarcode(
        try required("data"), type: try Consts.value("barcode", try required("type")),
        hri: try const("hri", "hri"), font: try const("font", "font"),
        // The SDK has no PARAM_DEFAULT for these: unspecified keeps the printer's current setting.
        width: int("width", unspecified), height: int("height", unspecified))
    case "addSymbol":
      return p.addSymbol(
        try required("data"), type: try Consts.value("symbol", try required("type")),
        level: try const("level", "level"),
        width: int("width", unspecified), height: int("height", unspecified), size: int("size", unspecified))
    // --- page mode ---
    case "addPageBegin": return p.addPageBegin()
    case "addPageEnd": return p.addPageEnd()
    case "addPageArea":
      return p.addPageArea(int("x", 0), y: int("y", 0), width: int("width", defaultInt), height: int("height", defaultInt))
    case "addPageDirection": return p.addPageDirection(try const("direction", "value"))
    case "addPagePosition": return p.addPagePosition(int("x", 0), y: int("y", 0))
    case "addPageLine":
      return p.addPageLine(int("x1", 0), y1: int("y1", 0), x2: int("x2", 0), y2: int("y2", 0), style: try const("line", "style"))
    case "addPageRectangle":
      return p.addPageRectangle(int("x1", 0), y1: int("y1", 0), x2: int("x2", 0), y2: int("y2", 0), style: try const("line", "style"))
    case "addRotateBegin": return p.addRotateBegin()
    case "addRotateEnd": return p.addRotateEnd()
    // --- hardware ---
    case "addPulse": return p.addPulse(try const("drawer", "drawer"), time: try const("pulse", "time"))
    case "addSound":
      return p.addSound(try const("soundPattern", "pattern"), repeat: int("repeat", defaultInt), cycle: int("cycle", defaultInt))
    case "printRawData", "addCommand":
      guard let bytes = c["value"] as? FlutterStandardTypedData else { throw Invalid(description: "expected bytes") }
      return p.addCommand(bytes.data)
    // --- receipt printers only ---
    case "addHLine": return try receipt().addHLine(int("x1", 0), x2: int("x2", 0), style: try const("line", "style"))
    case "addVLineBegin":
      var lineId: Int32 = 0
      let status = try receipt().addVLineBegin(int("x", 0), style: try const("line", "style"), lineId: &lineId)
      vLines[try required("lineId")] = lineId
      return status
    case "addVLineEnd":
      let key = try required("lineId")
      guard let lineId = vLines.removeValue(forKey: key) else { throw Invalid(description: "no open vertical line '\(key)'") }
      return try receipt().addVLineEnd(lineId)
    case "addLayout":
      return try receipt().addLayout(
        try Consts.value("layout", try required("type")),
        // No PARAM_DEFAULT here: 0 is the manual's "not specified (auto)".
        width: int("width", 0), height: int("height", 0),
        marginTop: int("marginTop", 0), marginBottom: int("marginBottom", 0),
        offsetCut: int("offsetCut", 0), offsetLabel: int("offsetLabel", 0))
    default:
      throw Invalid(description: "unknown command")
    }
  }
}

extension Dictionary where Key == String, Value == Any? {
  /// The command without its null arguments. Flutter's codec delivers a null map value as NSNull,
  /// not nil, so `compactMapValues { $0 }` alone would keep it.
  var withoutNulls: [String: Any] {
    compactMapValues { value -> Any? in
      guard let value = value, !(value is NSNull) else { return nil }
      return value
    }
  }
}
