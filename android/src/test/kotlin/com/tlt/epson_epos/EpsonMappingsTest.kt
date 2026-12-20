package com.tlt.epson_epos

import com.epson.epos2.Epos2CallbackCode
import com.epson.epos2.Epos2Exception
import com.epson.epos2.discovery.Discovery
import com.epson.epos2.printer.Printer
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertTrue

internal class EpsonMappingsTest {
  @Test
  fun seriesAndLangMapToSdkConstants() {
    assertEquals(Printer.TM_M30III, Consts.series("TM_M30III"))
    assertEquals(Printer.TM_T88VII, Consts.series("TM_T88VII"))
    assertEquals("UNKNOWN_CONSTANT", assertFailsWith<FlutterError> { Consts.series("UNKNOWN") }.code)
    assertFailsWith<FlutterError> { Consts.series("") }
    assertEquals(Printer.MODEL_KOREAN, Consts.value("printerLang", "MODEL_KOREAN"))
    assertEquals(Printer.MODEL_ANK, Consts.value("printerLang", null, Printer.MODEL_ANK))
  }

  @Test
  fun commandValuesMap() {
    assertEquals(Printer.CUT_FEED, Consts.value("cut", "CUT_FEED"))
    assertEquals(Printer.FULL_CUT_NO_FEED, Consts.value("cut", "FULL_CUT_NO_FEED"))
    assertEquals(Printer.PARAM_DEFAULT, Consts.value("cut", null, Printer.PARAM_DEFAULT))
    assertEquals(Printer.ALIGN_CENTER, Consts.value("align", "ALIGN_CENTER"))
    assertEquals(Printer.FONT_B, Consts.value("font", "FONT_B"))
    assertEquals(Printer.COLOR_2, Consts.value("color", "COLOR_2"))
    assertEquals(Printer.BARCODE_CODE128, Consts.value("barcode", "BARCODE_CODE128"))
    assertEquals(Printer.SYMBOL_QRCODE_MODEL_2, Consts.value("symbol", "SYMBOL_QRCODE_MODEL_2"))
    assertEquals(Printer.LEVEL_M, Consts.value("level", "LEVEL_M"))
    assertEquals(Printer.DRAWER_2PIN, Consts.value("drawer", "DRAWER_2PIN"))
    assertEquals(Printer.PULSE_100, Consts.value("pulse", "PULSE_100"))
    assertEquals(Discovery.PORTTYPE_BLUETOOTH_LE, Consts.value("portType", "PORTTYPE_BLUETOOTH_LE"))
    assertEquals("UNKNOWN_CONSTANT", assertFailsWith<FlutterError> { Consts.value("cut", "CUT_SIDEWAYS") }.code)
  }

  @Test
  fun everyConstantRoundTripsByName() {
    for ((group, byName) in EposConstants.groups) {
      assertTrue(byName.isNotEmpty(), "group $group is empty")
      for ((name, value) in byName) {
        assertEquals(value, Consts.value(group, name), "$group.$name")
        // Two names may share a value (e.g. aliases); the name must at least map back to it.
        assertEquals(value, Consts.value(group, Consts.name(group, value)), "$group.$name reverse")
      }
    }
  }

  @Test
  fun unknownValuesPassThroughAsValueNames() {
    assertEquals("VALUE_9999", Consts.name("paper", 9999))
    assertEquals(9999, Consts.value("paper", "VALUE_9999"))
    assertEquals("UNKNOWN", Consts.name("paper", Printer.UNKNOWN))
  }

  @Test
  fun errorAndCodeNames() {
    assertEquals("ERR_IN_USE", Consts.errorName(Epos2Exception.ERR_IN_USE))
    assertEquals("CODE_ERR_COVER_OPEN", Consts.codeName(Epos2CallbackCode.CODE_ERR_COVER_OPEN))
    assertEquals("Please close roll paper cover.", EpsonMappings.callbackCodeMessage(Epos2CallbackCode.CODE_ERR_COVER_OPEN))
  }

  @Test
  fun statusOfAnUnreachablePrinterIsUnknown() {
    val status = PrinterSession.statusMessage(null)
    assertEquals("UNKNOWN", status.connection)
    assertEquals("UNKNOWN", status.paper)
  }

  @Test
  fun nullStatusHasNoErrors() {
    assertEquals(emptyList(), EpsonMappings.statusErrorKeys(null))
  }
}
