package com.tlt.epson_epos

import android.graphics.BitmapFactory
import android.util.Base64
import com.epson.epos2.printer.Printer

/**
 * Applies print commands (maps built by the Dart `EpsonPrintCommand`) to a printer's
 * command buffer. Enum arguments are ePOS2 constant names; a missing optional
 * argument means the SDK default.
 *
 * Throws FlutterError("INVALID_COMMAND") for an unknown command or a bad argument, so
 * a job never prints half-built.
 */
internal class CommandApplier(private val printer: PrinterTarget) {
  /** `addVLineBegin` returns an SDK line id; Dart refers to lines by its own key. */
  private val vLines = HashMap<String, Int>()

  fun applyAll(commands: List<Map<String, Any?>>) {
    commands.forEachIndexed { i, command ->
      try {
        apply(command)
      } catch (e: FlutterError) {
        throw e
      } catch (e: com.epson.epos2.Epos2Exception) {
        throw FlutterError(
          "INVALID_COMMAND",
          "Command $i (${command["id"]}) was rejected by the printer SDK (${Consts.errorName(e.errorStatus)})."
        )
      } catch (e: Exception) {
        throw FlutterError("INVALID_COMMAND", "Command $i (${command["id"]}) is invalid: ${e.message ?: e}")
      }
    }
  }

  private fun apply(c: Map<String, Any?>) {
    val p = printer
    val d = Printer.PARAM_DEFAULT
    val u = Printer.PARAM_UNSPECIFIED
    when (c["id"] as? String ?: throw IllegalArgumentException("missing id")) {
      // --- text ---
      "appendText", "addText" -> p.addText((c["value"] ?: "").toString())
      "addTextAlign" -> p.addTextAlign(Consts.value("align", c["value"], d))
      "addTextFont" -> p.addTextFont(Consts.value("font", c["value"], d))
      "addTextSmooth" -> p.addTextSmooth(bool(c["value"]))
      "addTextSize" -> p.addTextSize(int(c, "width", d), int(c, "height", d))
      "addTextStyle" -> p.addTextStyle(
        bool(c["reverse"]), bool(c["ul"]), bool(c["em"]), Consts.value("color", c["color"], d)
      )
      "addTextLang" -> p.addTextLang(Consts.value("textLang", c["value"], d))
      "addTextRotate" -> p.addTextRotate(bool(c["value"]))
      "addLineSpace" -> p.addLineSpace(int(c, "value", d))
      "addHPosition" -> p.addHPosition(int(c, "value", d))
      // --- paper feed and cut ---
      "addFeedLine" -> p.addFeedLine(int(c, "value", d))
      "addFeedUnit" -> p.addFeedUnit(int(c, "value", d))
      "addFeedPosition" -> p.addFeedPosition(Consts.value("feedPosition", c["value"], d))
      "addCut" -> p.addCut(Consts.value("cut", c["value"], d))
      // --- graphics ---
      "addImage" -> {
        val bytes = Base64.decode(c["value"] as String, Base64.DEFAULT)
        val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
          ?: throw IllegalArgumentException("could not decode the image")
        p.addImage(
          bitmap,
          int(c, "posX", 0), int(c, "posY", 0),
          int(c, "width", bitmap.width), int(c, "height", bitmap.height),
          Consts.value("color", c["color"], Printer.COLOR_1),
          Consts.value("imageMode", c["mode"], Printer.MODE_MONO),
          Consts.value("halftone", c["halftone"], Printer.HALFTONE_DITHER),
          (c["brightness"] as? Number)?.toDouble() ?: 1.0,
          Consts.value("compress", c["compress"], Printer.COMPRESS_AUTO),
        )
      }
      "addLogo" -> p.addLogo(int(c, "key1", d), int(c, "key2", d))
      "addBarcode" -> p.addBarcode(
        c["data"] as String,
        Consts.value("barcode", c["type"].required("type")),
        Consts.value("hri", c["hri"], d),
        Consts.value("font", c["font"], d),
        // The SDK has no PARAM_DEFAULT for these: unspecified keeps the printer's current setting.
        int(c, "width", u), int(c, "height", u),
      )
      "addSymbol" -> p.addSymbol(
        c["data"] as String,
        Consts.value("symbol", c["type"].required("type")),
        Consts.value("level", c["level"], d),
        int(c, "width", u), int(c, "height", u), int(c, "size", u),
      )
      // --- page mode ---
      "addPageBegin" -> p.addPageBegin()
      "addPageEnd" -> p.addPageEnd()
      "addPageArea" -> p.addPageArea(int(c, "x", 0), int(c, "y", 0), int(c, "width", d), int(c, "height", d))
      "addPageDirection" -> p.addPageDirection(Consts.value("direction", c["value"], d))
      "addPagePosition" -> p.addPagePosition(int(c, "x", 0), int(c, "y", 0))
      "addPageLine" -> p.addPageLine(
        int(c, "x1", 0), int(c, "y1", 0), int(c, "x2", 0), int(c, "y2", 0),
        Consts.value("line", c["style"], d)
      )
      "addPageRectangle" -> p.addPageRectangle(
        int(c, "x1", 0), int(c, "y1", 0), int(c, "x2", 0), int(c, "y2", 0),
        Consts.value("line", c["style"], d)
      )
      "addRotateBegin" -> p.addRotateBegin()
      "addRotateEnd" -> p.addRotateEnd()
      // --- hardware ---
      "addPulse" -> p.addPulse(Consts.value("drawer", c["drawer"], d), Consts.value("pulse", c["time"], d))
      "addSound" -> p.addSound(
        Consts.value("soundPattern", c["pattern"], d), int(c, "repeat", d), int(c, "cycle", d)
      )
      "printRawData", "addCommand" -> p.addCommand(c["value"] as ByteArray)
      // --- receipt printers only (not Hybrid/LFC) ---
      "addHLine" -> p.addHLine(int(c, "x1", 0), int(c, "x2", 0), Consts.value("line", c["style"], d))
      "addVLineBegin" -> {
        val out = IntArray(1)
        p.addVLineBegin(int(c, "x", 0), Consts.value("line", c["style"], d), out)
        vLines[c["lineId"].required("lineId")] = out[0]
      }
      "addVLineEnd" -> {
        val key = c["lineId"].required("lineId")
        val lineId = vLines.remove(key) ?: throw IllegalArgumentException("no open vertical line '$key'")
        p.addVLineEnd(lineId)
      }
      "addLayout" -> p.addLayout(
        Consts.value("layout", c["type"].required("type")),
        // No PARAM_DEFAULT here: 0 is the manual's "not specified (auto)".
        int(c, "width", 0), int(c, "height", 0),
        int(c, "marginTop", 0), int(c, "marginBottom", 0),
        int(c, "offsetCut", 0), int(c, "offsetLabel", 0),
      )
      else -> throw IllegalArgumentException("unknown command")
    }
  }

  private fun bool(value: Any?): Int = when (value) {
    true -> Printer.TRUE
    false -> Printer.FALSE
    null -> Printer.PARAM_DEFAULT
    else -> throw IllegalArgumentException("expected a bool, got $value")
  }

  private fun int(c: Map<String, Any?>, key: String, default: Int): Int =
    (c[key] as Number?)?.toInt() ?: default

  private fun Any?.required(key: String): String = this?.toString() ?: throw IllegalArgumentException("missing '$key'")
}
