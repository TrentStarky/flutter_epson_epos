package com.tlt.epson_epos

import com.epson.epos2.Epos2Exception
import com.epson.epos2.linedisplay.LineDisplay

/**
 * Applies line display commands (maps built by the Dart `EpsonDisplayCommand`) to
 * the display's command buffer. Mirrors [CommandApplier]: enum arguments are ePOS2
 * constant names, and a missing optional argument means the SDK default.
 */
internal class DisplayCommandApplier(private val display: LineDisplay) {
  fun applyAll(commands: List<Map<String, Any?>>) {
    commands.forEachIndexed { i, command ->
      try {
        apply(command)
      } catch (e: FlutterError) {
        throw e
      } catch (e: Epos2Exception) {
        throw FlutterError(
          "INVALID_COMMAND",
          "Display command $i (${command["id"]}) was rejected by the SDK (${Consts.errorName(e.errorStatus)})."
        )
      } catch (e: Exception) {
        throw FlutterError("INVALID_COMMAND", "Display command $i (${command["id"]}) is invalid: ${e.message ?: e}")
      }
    }
  }

  private fun apply(c: Map<String, Any?>) {
    val d = LineDisplay.PARAM_DEFAULT
    // Positions and colours have no PARAM_DEFAULT; PARAM_UNUSE is what the SDK's short overloads pass.
    val u = LineDisplay.PARAM_UNUSE
    val dsp = display
    fun int(key: String, default: Int = d) = (c[key] as Number?)?.toInt() ?: default
    fun str(key: String) = c[key]?.toString() ?: throw IllegalArgumentException("missing '$key'")
    fun lang() = Consts.value("displayLang", c["lang"], d)
    when (c["id"] as? String ?: throw IllegalArgumentException("missing id")) {
      "initialize" -> dsp.addInitialize()
      "createWindow" -> dsp.addCreateWindow(
        int("number"), int("x"), int("y"), int("width"), int("height"), Consts.value("scrollMode", c["scrollMode"], d)
      )
      "destroyWindow" -> dsp.addDestroyWindow(int("number"))
      "setCurrentWindow" -> dsp.addSetCurrentWindow(int("number"))
      "clearCurrentWindow" -> dsp.addClearCurrentWindow()
      "setCursorPosition" -> dsp.addSetCursorPosition(int("x"), int("y"))
      "moveCursorPosition" -> dsp.addMoveCursorPosition(Consts.value("cursorMove", str("position")))
      "setCursorType" -> dsp.addSetCursorType(Consts.value("cursorType", str("type")))
      "text" -> {
        val data = str("data")
        val hasPos = c["x"] != null || c["y"] != null
        val hasColor = c["r"] != null || c["g"] != null || c["b"] != null
        when {
          hasColor -> dsp.addText(data, int("x", u), int("y", u), lang(), int("r", u), int("g", u), int("b", u))
          hasPos && c["lang"] != null -> dsp.addText(data, int("x", u), int("y", u), lang())
          hasPos -> dsp.addText(data, int("x", u), int("y", u))
          c["lang"] != null -> dsp.addText(data, lang())
          else -> dsp.addText(data)
        }
      }
      "reverseText" -> {
        val data = str("data")
        val hasPos = c["x"] != null || c["y"] != null
        when {
          hasPos && c["lang"] != null -> dsp.addReverseText(data, int("x", u), int("y", u), lang())
          hasPos -> dsp.addReverseText(data, int("x", u), int("y", u))
          c["lang"] != null -> dsp.addReverseText(data, lang())
          else -> dsp.addReverseText(data)
        }
      }
      "marqueeText" -> dsp.addMarqueeText(
        str("data"), Consts.value("marquee", c["format"], d),
        int("unitWait"), int("repeatWait"), int("repeatCount"), lang(),
      )
      "setBlink" -> dsp.addSetBlink(int("interval"))
      "setBrightness" -> dsp.addSetBrightness(Consts.value("brightness", str("brightness")))
      "showClock" -> dsp.addShowClock()
      "command" -> dsp.addCommand(c["value"] as ByteArray)
      "createScreen" -> dsp.addCreateScreen(Consts.value("screenMode", str("mode")))
      "createScreenCustom" -> dsp.addCreateScreenCustom(Consts.value("screenMode", str("mode")), int("column"), int("row"))
      "backgroundColor" -> {
        val row = when (val r = c["row"]) {
          is String -> Consts.value("displayRows", r)
          is Number -> r.toInt()
          else -> throw IllegalArgumentException("missing 'row'")
        }
        dsp.addBackgroundColor(row, int("r"), int("g"), int("b"))
      }
      "startSlideShow" -> dsp.addStartSlideShow(int("interval"))
      "stopSlideShow" -> dsp.addStopSlideShow()
      "symbol" -> dsp.addSymbol(
        str("data"), Consts.value("displaySymbol", str("type")), Consts.value("displayLevel", c["level"], d),
        int("width", 3), int("height", 3), int("dotX", 0), int("dotY", 0),
        if (c["quietZone"] == true) LineDisplay.TRUE else LineDisplay.FALSE,
      )
      // Width and height 0 show the image at its own size (there's no PARAM_DEFAULT).
      "downloadImage" -> dsp.addDownloadImage(int("key1"), int("key2"), int("dotX", 0), int("dotY", 0), int("width", 0), int("height", 0))
      "registerDownloadImage" -> dsp.addRegisterDownloadImage(c["value"] as ByteArray, int("key1"), int("key2"))
      "nvImage" -> dsp.addNVImage(int("key1"), int("key2"), int("dotX", 0), int("dotY", 0), int("width", 0), int("height", 0))
      "clearImage" -> dsp.addClearImage()
      "clearSymbol" -> dsp.addClearSymbol()
      "createTextArea" -> dsp.addCreateTextArea(
        int("number"), int("x"), int("y"), int("width"), int("height"), Consts.value("scrollMode", c["scrollMode"], d)
      )
      "destroyTextArea" -> dsp.addDestroyTextArea(int("number"))
      "setCurrentTextArea" -> dsp.addSetCurrentTextArea(int("number"))
      "clearCurrentTextArea" -> dsp.addClearCurrentTextArea()
      else -> throw IllegalArgumentException("unknown command")
    }
  }
}
