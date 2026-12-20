import Flutter
import XCTest
import libepos2

@testable import epson_epos

/// Applies commands to real SDK objects (no printer needed: the SDK validates add* arguments
/// when they're called). Commands go through Flutter's codec first, so they arrive exactly as
/// they do from Dart, with nulls as NSNull.
final class CommandApplierTests: XCTestCase {
  private func decoded(_ commands: [[String: Any]]) -> [[String: Any?]] {
    let codec = FlutterStandardMessageCodec.sharedInstance()
    let data = codec.encode(commands)
    return codec.decode(data) as! [[String: Any?]]
  }

  private func printer() -> Epos2Printer {
    Epos2Printer(printerSeries: Int32(EPOS2_TM_M30.rawValue), lang: Int32(EPOS2_MODEL_ANK.rawValue))!
  }

  private func apply(_ commands: [[String: Any]], file: StaticString = #filePath, line: UInt = #line) {
    do { try CommandApplier(printer()).applyAll(decoded(commands)) } catch let e as PigeonError {
      XCTFail("\(e.code): \(e.message ?? "")", file: file, line: line)
    } catch { XCTFail("\(error)", file: file, line: line) }
  }

  func testTextStyleWithNullArguments() {
    // EpsonPrintCommand.addTextStyle(bold: true) sends the other three as null.
    apply([["id": "addTextStyle", "reverse": NSNull(), "ul": NSNull(), "em": true, "color": NSNull()]])
    apply([["id": "addTextStyle", "reverse": NSNull(), "ul": NSNull(), "em": NSNull(), "color": NSNull()]])
  }

  func testReceiptLayoutWithOnlyTheWidth() {
    apply([["id": "addLayout", "type": "LAYOUT_RECEIPT", "width": 580, "height": NSNull(),
            "marginTop": NSNull(), "marginBottom": NSNull(), "offsetCut": NSNull(), "offsetLabel": NSNull()]])
  }

  func testLayoutForLabels() {
    apply([["id": "addLayout", "type": "LAYOUT_LABEL", "width": 580, "height": 300,
            "marginTop": NSNull(), "marginBottom": NSNull(), "offsetCut": NSNull(), "offsetLabel": NSNull()]])
  }

  func testBarcodeWithDefaults() {
    apply([["id": "addBarcode", "data": "4901234567894", "type": "BARCODE_EAN13", "hri": NSNull(),
            "font": NSNull(), "width": NSNull(), "height": NSNull()]])
  }

  func testSymbolWithDefaults() {
    apply([["id": "addSymbol", "data": "hello", "type": "SYMBOL_PDF417_STANDARD", "level": NSNull(),
            "width": NSNull(), "height": NSNull(), "size": NSNull()]])
    apply([["id": "addSymbol", "data": "hello", "type": "SYMBOL_QRCODE_MODEL_2", "level": "LEVEL_M",
            "width": 3, "height": 3, "size": 0]])
  }

  func testDisplayCommandsWithNullArguments() throws {
    let display = Epos2LineDisplay(displayModel: Int32(EPOS2_DM_D30.rawValue))!
    let commands = decoded([
      ["id": "initialize"],
      // EpsonDisplayCommand.text('Hello') sends position, language and colour as null.
      ["id": "text", "data": "Hello", "x": NSNull(), "y": NSNull(), "lang": NSNull(), "r": NSNull(), "g": NSNull(), "b": NSNull()],
    ])
    do { try DisplayCommandApplier(display).applyAll(commands) } catch let e as PigeonError {
      XCTFail("\(e.code): \(e.message ?? "")")
    }
  }
}
