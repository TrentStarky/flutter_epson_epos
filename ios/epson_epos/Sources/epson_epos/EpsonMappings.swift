import Foundation
import libepos2

/// The human-readable error messages (mirrors Android's EpsonMappings.kt).
enum EpsonMappings {

  /// Every error the status reports, most fundamental first.
  static func statusErrorKeys(_ status: Epos2PrinterStatusInfo?) -> [String] {
    guard let s = status else { return [] }
    var keys: [String] = []
    if s.connection == EPOS2_FALSE { keys.append("err_no_response") }
    else if s.online == EPOS2_FALSE { keys.append("err_offline") }
    if s.coverOpen == EPOS2_TRUE { keys.append("err_cover_open") }
    if s.paper == v(EPOS2_PAPER_EMPTY) { keys.append("err_receipt_end") }
    if s.paperFeed == EPOS2_TRUE || s.panelSwitch == v(EPOS2_SWITCH_ON) { keys.append("err_paper_feed") }
    switch s.errorStatus {
    case v(EPOS2_MECHANICAL_ERR), v(EPOS2_AUTOCUTTER_ERR): keys += ["err_autocutter", "err_need_recover"]
    case v(EPOS2_UNRECOVER_ERR): keys.append("err_unrecover")
    case v(EPOS2_AUTORECOVER_ERR):
      switch s.autoRecoverError {
      case v(EPOS2_HEAD_OVERHEAT): keys += ["err_overheat", "err_head"]
      case v(EPOS2_MOTOR_OVERHEAT): keys += ["err_overheat", "err_motor"]
      case v(EPOS2_BATTERY_OVERHEAT): keys += ["err_overheat", "err_battery"]
      case v(EPOS2_WRONG_PAPER): keys.append("err_wrong_paper")
      default: break
      }
    default: break
    }
    if s.batteryLevel == v(EPOS2_BATTERY_LEVEL_0) { keys.append("err_battery_real_end") }
    return keys
  }

  static func errorMessage(_ key: String) -> String {
    switch key {
    case "warn_receipt_near_end": return "Roll paper is nearly empty."
    case "warn_battery_near_end": return "Battery level of printer is low."
    case "err_no_response": return "Please check the connection of the printer and the mobile terminal.\nConnection couldn't be established."
    case "err_cover_open": return "Please close roll paper cover."
    case "err_receipt_end": return "Please check roll paper."
    case "err_paper_feed": return "Please release a paper feed switch."
    case "err_autocutter": return "Please remove jammed paper and close roll paper cover.\nRemove any jammed paper or foreign substances in the printer, and then turn the printer off and turn the printer on again."
    case "err_need_recover": return "Then, If the printer doesn't recover from error, please cycle the power switch."
    case "err_unrecover": return "Please cycle the power switch of the printer.\nIf the same error occurs after the power is cycled, the printer may out of order."
    case "err_overheat": return "Please wait until error LED of the printer turns off."
    case "err_head": return "Print head of printer is hot."
    case "err_motor": return "Motor Driver IC of printer is hot."
    case "err_battery": return "Battery of printer is hot."
    case "err_wrong_paper": return "Please set correct roll paper."
    case "err_battery_real_end": return "Please connect AC adapter or change the battery.\nBattery of printer is almost empty."
    case "err_offline": return "Printer is offline."
    default: return "Unknown error. Please check the power and communication status of the printer."
    }
  }

  static func connectErrorMessage(_ status: Int32) -> String {
    switch status {
    case v(EPOS2_ERR_IN_USE):
      return "The printer is in use by another device. Please try again."
    case v(EPOS2_ERR_NOT_FOUND), v(EPOS2_ERR_CONNECT), v(EPOS2_ERR_TIMEOUT):
      return "Can not connect to the printer. \(errorMessage("err_no_response"))"
    default:
      return "Can not connect to the printer (\(Consts.errorName(status)))."
    }
  }

  static func callbackCodeMessage(_ code: Int32) -> String {
    switch code {
    case v(EPOS2_CODE_ERR_TIMEOUT): return "The printer did not respond in time."
    case v(EPOS2_CODE_ERR_NOT_FOUND): return "The printer could not be found."
    case v(EPOS2_CODE_ERR_COVER_OPEN): return errorMessage("err_cover_open")
    case v(EPOS2_CODE_ERR_EMPTY): return errorMessage("err_receipt_end")
    case v(EPOS2_CODE_ERR_AUTORECOVER): return errorMessage("err_overheat")
    case v(EPOS2_CODE_ERR_CUTTER): return errorMessage("err_autocutter")
    case v(EPOS2_CODE_ERR_MECHANICAL): return errorMessage("err_need_recover")
    case v(EPOS2_CODE_ERR_UNRECOVERABLE): return errorMessage("err_unrecover")
    case v(EPOS2_CODE_PRINTING): return "The printer is busy printing another job."
    default: return "Failed (\(Consts.codeName(code)))."
    }
  }

  /// Combines every problem the status reports; falls back to `fallback` when it reports none.
  static func statusErrorMessage(_ status: Epos2PrinterStatusInfo?, fallback: String) -> String {
    let parts = statusErrorKeys(status).map(errorMessage)
    return parts.isEmpty ? fallback : parts.joined(separator: "\n")
  }
}
