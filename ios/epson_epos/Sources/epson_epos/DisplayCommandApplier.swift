import Flutter
import Foundation
import libepos2

/// Applies line display commands (maps built by the Dart `EpsonDisplayCommand`) to the
/// display's command buffer. Mirrors Android's DisplayCommandApplier.kt.
final class DisplayCommandApplier {
  private let display: Epos2LineDisplay

  init(_ display: Epos2LineDisplay) { self.display = display }

  func applyAll(_ commands: [[String: Any?]]) throws {
    for (i, command) in commands.enumerated() {
      let id = command["id"] as? String ?? "?"
      do {
        let status = try apply(command.withoutNulls)
        if status != v(EPOS2_SUCCESS) {
          throw PigeonError(
            code: "INVALID_COMMAND",
            message: "Display command \(i) (\(id)) was rejected by the SDK (\(Consts.errorName(status))).", details: nil)
        }
      } catch let error as PigeonError where ["INVALID_COMMAND", "UNKNOWN_CONSTANT", "UNSUPPORTED"].contains(error.code) {
        throw error
      } catch {
        throw PigeonError(code: "INVALID_COMMAND", message: "Display command \(i) (\(id)) is invalid: \(error)", details: nil)
      }
    }
  }

  private struct Invalid: Error, CustomStringConvertible { let description: String }

  private func apply(_ c: [String: Any]) throws -> Int32 {
    let dsp = display
    let d = EPOS2_PARAM_DEFAULT
    // Positions and colours have no PARAM_DEFAULT; PARAM_UNUSE is what the SDK's short overloads pass.
    let u = Int(EPOS2_PARAM_UNUSE)
    func int(_ key: String, _ fallback: Int = Int(EPOS2_PARAM_DEFAULT)) -> Int { (c[key] as? NSNumber)?.intValue ?? fallback }
    func const(_ group: String, _ key: String) throws -> Int32 { try Consts.value(group, c[key], default: d) }
    func required(_ key: String) throws -> String {
      guard let value = c[key] else { throw Invalid(description: "missing '\(key)'") }
      return "\(value)"
    }
    func bytes(_ key: String) throws -> Data {
      guard let b = c[key] as? FlutterStandardTypedData else { throw Invalid(description: "expected bytes in '\(key)'") }
      return b.data
    }
    func lang() throws -> Int32 { try const("displayLang", "lang") }
    let hasPos = c["x"] != nil || c["y"] != nil
    let hasLang = c["lang"] != nil

    guard let id = c["id"] as? String else { throw Invalid(description: "missing id") }
    switch id {
    case "initialize": return dsp.addInitialize()
    case "createWindow":
      return dsp.addCreateWindow(
        int("number"), x: int("x"), y: int("y"), width: int("width"), height: int("height"),
        scrollMode: try const("scrollMode", "scrollMode"))
    case "destroyWindow": return dsp.addDestroyWindow(int("number"))
    case "setCurrentWindow": return dsp.addSetCurrentWindow(int("number"))
    case "clearCurrentWindow": return dsp.addClearCurrentWindow()
    case "setCursorPosition": return dsp.addSetCursorPosition(int("x"), y: int("y"))
    case "moveCursorPosition": return dsp.addMoveCursorPosition(try Consts.value("cursorMove", try required("position")))
    case "setCursorType": return dsp.addSetCursorType(try Consts.value("cursorType", try required("type")))
    case "text":
      let data = try required("data")
      if c["r"] != nil || c["g"] != nil || c["b"] != nil {
        return dsp.addText(data, x: int("x", u), y: int("y", u), lang: try lang(), r: int("r", u), g: int("g", u), b: int("b", u))
      }
      if hasPos && hasLang { return dsp.addText(data, x: int("x", u), y: int("y", u), lang: try lang()) }
      if hasPos { return dsp.addText(data, x: int("x", u), y: int("y", u)) }
      if hasLang { return dsp.addText(data, lang: try lang()) }
      return dsp.addText(data)
    case "reverseText":
      let data = try required("data")
      if hasPos && hasLang { return dsp.addReverseText(data, x: int("x", u), y: int("y", u), lang: try lang()) }
      if hasPos { return dsp.addReverseText(data, x: int("x", u), y: int("y", u)) }
      if hasLang { return dsp.addReverseText(data, lang: try lang()) }
      return dsp.addReverseText(data)
    case "marqueeText":
      return dsp.addMarqueeText(
        try required("data"), format: try const("marquee", "format"),
        unitWait: int("unitWait"), repeatWait: int("repeatWait"), repeatCount: int("repeatCount"), lang: try lang())
    case "setBlink": return dsp.addSetBlink(int("interval"))
    case "setBrightness": return dsp.addSetBrightness(try Consts.value("brightness", try required("brightness")))
    case "showClock": return dsp.addShowClock()
    case "command": return dsp.addCommand(try bytes("value"))
    case "createScreen": return dsp.addCreateScreen(try Consts.value("screenMode", try required("mode")))
    case "createScreenCustom":
      return dsp.addCreateScreenCustom(try Consts.value("screenMode", try required("mode")), column: int("column"), row: int("row"))
    case "backgroundColor":
      let row: Int32
      switch c["row"] {
      case let name as String: row = try Consts.value("displayRows", name)
      case let n as NSNumber: row = n.int32Value
      default: throw Invalid(description: "missing 'row'")
      }
      return dsp.addBackgroundColor(row, r: int("r"), g: int("g"), b: int("b"))
    case "startSlideShow": return dsp.addStartSlideShow(int("interval"))
    case "stopSlideShow": return dsp.addStopSlideShow()
    case "symbol":
      let quietZone = (c["quietZone"] as? Bool) == true ? EPOS2_TRUE : EPOS2_FALSE
      return dsp.addSymbol(
        try required("data"), type: try Consts.value("displaySymbol", try required("type")),
        level: try const("displayLevel", "level"), width: int("width", 3), height: int("height", 3),
        dotX: int("dotX", 0), dotY: int("dotY", 0), quietZone: quietZone)
    case "downloadImage":
      return dsp.addDownloadImage(
        int("key1"), key2: int("key2"), dotX: int("dotX", 0), dotY: int("dotY", 0), width: int("width", 0), height: int("height", 0))
    case "registerDownloadImage":
      return dsp.addRegisterDownloadImage(try bytes("value"), key1: int("key1"), key2: int("key2"))
    case "nvImage":
      return dsp.addNVImage(
        int("key1"), key2: int("key2"), dotX: int("dotX", 0), dotY: int("dotY", 0), width: int("width", 0), height: int("height", 0))
    case "clearImage": return dsp.addClearImage()
    case "clearSymbol": return dsp.addClearSymbol()
    case "createTextArea":
      return dsp.addCreateTextArea(
        int("number"), x: int("x"), y: int("y"), width: int("width"), height: int("height"),
        scrollMode: try const("scrollMode", "scrollMode"))
    case "destroyTextArea": return dsp.addDestroyTextArea(int("number"))
    case "setCurrentTextArea": return dsp.addSetCurrentTextArea(int("number"))
    case "clearCurrentTextArea": return dsp.addClearCurrentTextArea()
    default:
      throw Invalid(description: "unknown command")
    }
  }
}
