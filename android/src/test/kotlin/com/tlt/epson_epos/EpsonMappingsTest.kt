package com.tlt.epson_epos

import com.epson.epos2.printer.Printer
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

internal class EpsonMappingsTest {
  @Test
  fun seriesMapsToSdkConstants() {
    assertEquals(Printer.TM_M30III, EpsonMappings.seriesToConstant("TM_M30III"))
    assertEquals(Printer.TM_T88VII, EpsonMappings.seriesToConstant("TM_T88VII"))
    assertEquals(Printer.TM_M10, EpsonMappings.seriesToConstant("UNKNOWN"))
  }

  @Test
  fun paperWidthRoundTrips() {
    for (mm in listOf(58, 60, 70, 76, 80)) {
      val setting = EpsonMappings.paperWidthToSetting(mm)!!
      assertEquals(mm, EpsonMappings.paperWidthFromSetting(setting))
    }
    assertEquals(Printer.SETTING_PAPERWIDTH_58_0, EpsonMappings.paperWidthToSetting(58))
    assertNull(EpsonMappings.paperWidthToSetting(72))
  }

  @Test
  fun commandValuesMap() {
    assertEquals(Printer.CUT_FEED, EpsonMappings.cut("CUT_FEED"))
    assertEquals(Printer.PARAM_DEFAULT, EpsonMappings.cut(null))
    assertEquals(Printer.ALIGN_CENTER, EpsonMappings.align("CENTER"))
    assertEquals(Printer.FONT_B, EpsonMappings.font("FONT_B"))
    assertEquals(Printer.COLOR_2, EpsonMappings.color("COLOR_2"))
    assertEquals(Printer.TRUE, EpsonMappings.tristate(true))
    assertEquals(Printer.PARAM_DEFAULT, EpsonMappings.tristate(null))
  }

  @Test
  fun nullStatusHasNoErrors() {
    assertEquals(emptyList(), EpsonMappings.statusErrorKeys(null))
  }
}
