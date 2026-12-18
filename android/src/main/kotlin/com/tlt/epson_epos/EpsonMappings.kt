package com.tlt.epson_epos

import com.epson.epos2.printer.Printer
import com.epson.epos2.printer.PrinterStatusInfo

/** Pure mappings between the Dart API's strings and ePOS2 SDK constants. */
internal object EpsonMappings {

  fun seriesToConstant(series: String): Int = when (series) {
    "TM_M10" -> Printer.TM_M10
    "TM_M30" -> Printer.TM_M30
    "TM_M30II" -> Printer.TM_M30II
    "TM_M30III" -> Printer.TM_M30III
    "TM_M50" -> Printer.TM_M50
    "TM_M50II" -> Printer.TM_M50II
    "TM_M55" -> Printer.TM_M55
    "TM_P20" -> Printer.TM_P20
    "TM_P20II" -> Printer.TM_P20II
    "TM_P60" -> Printer.TM_P60
    "TM_P60II" -> Printer.TM_P60II
    "TM_P80" -> Printer.TM_P80
    "TM_P80II" -> Printer.TM_P80II
    "TM_T20" -> Printer.TM_T20
    "TM_T60" -> Printer.TM_T60
    "TM_T70" -> Printer.TM_T70
    "TM_T81" -> Printer.TM_T81
    "TM_T82" -> Printer.TM_T82
    "TM_T83" -> Printer.TM_T83
    "TM_T83III" -> Printer.TM_T83III
    "TM_T88" -> Printer.TM_T88
    "TM_T88VII" -> Printer.TM_T88VII
    "TM_T90" -> Printer.TM_T90
    "TM_T90KP" -> Printer.TM_T90KP
    "TM_T100" -> Printer.TM_T100
    "TM_U220" -> Printer.TM_U220
    "TM_U220II" -> Printer.TM_U220II
    "TM_U330" -> Printer.TM_U330
    "TM_L90" -> Printer.TM_L90
    "TM_L90LFC" -> Printer.TM_L90LFC
    "TM_L100" -> Printer.TM_L100
    "TM_H6000" -> Printer.TM_H6000
    else -> Printer.TM_M10 // Same as the previous fallback (0).
  }

  private val paperWidths = mapOf(
    58 to Printer.SETTING_PAPERWIDTH_58_0,
    60 to Printer.SETTING_PAPERWIDTH_60_0,
    70 to Printer.SETTING_PAPERWIDTH_70_0,
    76 to Printer.SETTING_PAPERWIDTH_76_0,
    80 to Printer.SETTING_PAPERWIDTH_80_0,
  )

  /** Paper width in mm to the SDK setting value, or null if unsupported. */
  fun paperWidthToSetting(mm: Int): Int? = paperWidths[mm]

  /** SDK setting value to paper width in mm, or the raw value if unknown. */
  fun paperWidthFromSetting(value: Int): Int =
    paperWidths.entries.firstOrNull { it.value == value }?.key ?: value

  fun cut(value: String?): Int = when (value) {
    "CUT_FEED" -> Printer.CUT_FEED
    "CUT_NO_FEED" -> Printer.CUT_NO_FEED
    "CUT_RESERVE" -> Printer.CUT_RESERVE
    else -> Printer.PARAM_DEFAULT
  }

  fun align(value: String?): Int = when (value) {
    "LEFT" -> Printer.ALIGN_LEFT
    "CENTER" -> Printer.ALIGN_CENTER
    "RIGHT" -> Printer.ALIGN_RIGHT
    else -> Printer.PARAM_DEFAULT
  }

  fun font(value: String?): Int = when (value) {
    "FONT_A" -> Printer.FONT_A
    "FONT_B" -> Printer.FONT_B
    "FONT_C" -> Printer.FONT_C
    "FONT_D" -> Printer.FONT_D
    "FONT_E" -> Printer.FONT_E
    else -> Printer.PARAM_DEFAULT
  }

  fun color(value: String?): Int = when (value) {
    "COLOR_NONE" -> Printer.COLOR_NONE
    "COLOR_1" -> Printer.COLOR_1
    "COLOR_2" -> Printer.COLOR_2
    "COLOR_3" -> Printer.COLOR_3
    "COLOR_4" -> Printer.COLOR_4
    else -> Printer.PARAM_DEFAULT
  }

  fun tristate(value: Boolean?): Int = when (value) {
    true -> Printer.TRUE
    false -> Printer.FALSE
    null -> Printer.PARAM_DEFAULT
  }

  /** Every error the status reports, most fundamental first. */
  fun statusErrorKeys(status: PrinterStatusInfo?): List<String> {
    if (status == null) return emptyList()
    val keys = ArrayList<String>()
    if (status.connection == Printer.FALSE) keys += "err_no_response"
    else if (status.online == Printer.FALSE) keys += "err_offline"
    if (status.coverOpen == Printer.TRUE) keys += "err_cover_open"
    if (status.paper == Printer.PAPER_EMPTY) keys += "err_receipt_end"
    if (status.paperFeed == Printer.TRUE || status.panelSwitch == Printer.SWITCH_ON) keys += "err_paper_feed"
    when (status.errorStatus) {
      Printer.MECHANICAL_ERR, Printer.AUTOCUTTER_ERR -> keys += listOf("err_autocutter", "err_need_recover")
      Printer.UNRECOVER_ERR -> keys += "err_unrecover"
      Printer.AUTORECOVER_ERR -> when (status.autoRecoverError) {
        Printer.HEAD_OVERHEAT -> keys += listOf("err_overheat", "err_head")
        Printer.MOTOR_OVERHEAT -> keys += listOf("err_overheat", "err_motor")
        Printer.BATTERY_OVERHEAT -> keys += listOf("err_overheat", "err_battery")
        Printer.WRONG_PAPER -> keys += "err_wrong_paper"
      }
    }
    if (status.batteryLevel == Printer.BATTERY_LEVEL_0) keys += "err_battery_real_end"
    return keys
  }

  fun errorMessage(key: String): String = when (key) {
    "warn_receipt_near_end" -> "Roll paper is nearly empty."
    "warn_battery_near_end" -> "Battery level of printer is low."
    "err_no_response" -> "Please check the connection of the printer and the mobile terminal.\nConnection couldn't be established."
    "err_cover_open" -> "Please close roll paper cover."
    "err_receipt_end" -> "Please check roll paper."
    "err_paper_feed" -> "Please release a paper feed switch."
    "err_autocutter" -> "Please remove jammed paper and close roll paper cover.\nRemove any jammed paper or foreign substances in the printer, and then turn the printer off and turn the printer on again."
    "err_need_recover" -> "Then, If the printer doesn't recover from error, please cycle the power switch."
    "err_unrecover" -> "Please cycle the power switch of the printer.\nIf the same error occurs after the power is cycled, the printer may out of order."
    "err_overheat" -> "Please wait until error LED of the printer turns off."
    "err_head" -> "Print head of printer is hot."
    "err_motor" -> "Motor Driver IC of printer is hot."
    "err_battery" -> "Battery of printer is hot."
    "err_wrong_paper" -> "Please set correct roll paper."
    "err_battery_real_end" -> "Please connect AC adapter or change the battery.\nBattery of printer is almost empty."
    "err_offline" -> "Printer is offline."
    else -> "Unknown error. Please check the power and communication status of the printer."
  }
}
