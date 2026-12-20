package com.tlt.epson_epos

import com.epson.epos2.Epos2CallbackCode
import com.epson.epos2.Epos2Exception
import com.epson.epos2.printer.Printer
import com.epson.epos2.printer.PrinterStatusInfo

/** The human-readable error messages. Pure, so unit-testable. */
internal object EpsonMappings {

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

  fun connectErrorMessage(errorStatus: Int): String = when (errorStatus) {
    Epos2Exception.ERR_IN_USE -> "The printer is in use by another device. Please try again."
    Epos2Exception.ERR_NOT_FOUND, Epos2Exception.ERR_CONNECT, Epos2Exception.ERR_TIMEOUT ->
      "Can not connect to the printer. ${errorMessage("err_no_response")}"
    else -> "Can not connect to the printer (${Consts.errorName(errorStatus)})."
  }

  fun callbackCodeMessage(code: Int): String = when (code) {
    Epos2CallbackCode.CODE_ERR_TIMEOUT -> "The printer did not respond in time."
    Epos2CallbackCode.CODE_ERR_NOT_FOUND -> "The printer could not be found."
    Epos2CallbackCode.CODE_ERR_COVER_OPEN -> errorMessage("err_cover_open")
    Epos2CallbackCode.CODE_ERR_EMPTY -> errorMessage("err_receipt_end")
    Epos2CallbackCode.CODE_ERR_AUTORECOVER -> errorMessage("err_overheat")
    Epos2CallbackCode.CODE_ERR_CUTTER -> errorMessage("err_autocutter")
    Epos2CallbackCode.CODE_ERR_MECHANICAL -> errorMessage("err_need_recover")
    Epos2CallbackCode.CODE_ERR_UNRECOVERABLE -> errorMessage("err_unrecover")
    Epos2CallbackCode.CODE_PRINTING -> "The printer is busy printing another job."
    else -> "Failed (${Consts.codeName(code)})."
  }

  /** Combines every problem the status reports; falls back to [fallback] when it reports none. */
  fun statusErrorMessage(status: PrinterStatusInfo?, fallback: String): String {
    val parts = statusErrorKeys(status).map { errorMessage(it) }
    return if (parts.isEmpty()) fallback else parts.joinToString("\n")
  }
}
