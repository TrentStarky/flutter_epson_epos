import Foundation

/// Pure mappings between the Dart API's strings and ePOS2 SDK constants (mirrors Android's EpsonMappings.kt).
enum EpsonMappings {

  static func series(_ series: String) -> Int32 {
    switch series {
    case "TM_M10": return v(EPOS2_TM_M10)
    case "TM_M30": return v(EPOS2_TM_M30)
    case "TM_M30II": return v(EPOS2_TM_M30II)
    case "TM_M30III": return v(EPOS2_TM_M30III)
    case "TM_M50": return v(EPOS2_TM_M50)
    case "TM_M50II": return v(EPOS2_TM_M50II)
    case "TM_M55": return v(EPOS2_TM_M55)
    case "TM_P20": return v(EPOS2_TM_P20)
    case "TM_P20II": return v(EPOS2_TM_P20II)
    case "TM_P60": return v(EPOS2_TM_P60)
    case "TM_P60II": return v(EPOS2_TM_P60II)
    case "TM_P80": return v(EPOS2_TM_P80)
    case "TM_P80II": return v(EPOS2_TM_P80II)
    case "TM_T20": return v(EPOS2_TM_T20)
    case "TM_T60": return v(EPOS2_TM_T60)
    case "TM_T70": return v(EPOS2_TM_T70)
    case "TM_T81": return v(EPOS2_TM_T81)
    case "TM_T82": return v(EPOS2_TM_T82)
    case "TM_T83": return v(EPOS2_TM_T83)
    case "TM_T83III": return v(EPOS2_TM_T83III)
    case "TM_T88": return v(EPOS2_TM_T88)
    case "TM_T88VII": return v(EPOS2_TM_T88VII)
    case "TM_T90": return v(EPOS2_TM_T90)
    case "TM_T90KP": return v(EPOS2_TM_T90KP)
    case "TM_T100": return v(EPOS2_TM_T100)
    case "TM_U220": return v(EPOS2_TM_U220)
    // TM_U220II needs iOS SDK 2.28+; the bundled 2.27 doesn't have it. Closest match:
    case "TM_U220II": return v(EPOS2_TM_U220)
    case "TM_U330": return v(EPOS2_TM_U330)
    case "TM_L90": return v(EPOS2_TM_L90)
    case "TM_L90LFC": return v(EPOS2_TM_L90LFC)
    case "TM_L100": return v(EPOS2_TM_L100)
    case "TM_H6000": return v(EPOS2_TM_H6000)
    default: return v(EPOS2_TM_M10)
    }
  }

  private static let paperWidths: [Int: Int32] = [
    58: v(EPOS2_PRINTER_SETTING_PAPERWIDTH_58_0),
    60: v(EPOS2_PRINTER_SETTING_PAPERWIDTH_60_0),
    70: v(EPOS2_PRINTER_SETTING_PAPERWIDTH_70_0),
    76: v(EPOS2_PRINTER_SETTING_PAPERWIDTH_76_0),
    80: v(EPOS2_PRINTER_SETTING_PAPERWIDTH_80_0),
  ]

  static func paperWidthToSetting(_ mm: Int) -> Int32? { paperWidths[mm] }

  static func paperWidthFromSetting(_ value: Int32) -> Int {
    paperWidths.first { $0.value == value }?.key ?? Int(value)
  }

  static func cut(_ value: String?) -> Int32 {
    switch value {
    case "CUT_FEED": return v(EPOS2_CUT_FEED)
    case "CUT_NO_FEED": return v(EPOS2_CUT_NO_FEED)
    case "CUT_RESERVE": return v(EPOS2_CUT_RESERVE)
    default: return EPOS2_PARAM_DEFAULT
    }
  }

  static func align(_ value: String?) -> Int32 {
    switch value {
    case "LEFT": return v(EPOS2_ALIGN_LEFT)
    case "CENTER": return v(EPOS2_ALIGN_CENTER)
    case "RIGHT": return v(EPOS2_ALIGN_RIGHT)
    default: return EPOS2_PARAM_DEFAULT
    }
  }

  static func font(_ value: String?) -> Int32 {
    switch value {
    case "FONT_A": return v(EPOS2_FONT_A)
    case "FONT_B": return v(EPOS2_FONT_B)
    case "FONT_C": return v(EPOS2_FONT_C)
    case "FONT_D": return v(EPOS2_FONT_D)
    case "FONT_E": return v(EPOS2_FONT_E)
    default: return EPOS2_PARAM_DEFAULT
    }
  }

  static func color(_ value: String?) -> Int32 {
    switch value {
    case "COLOR_NONE": return v(EPOS2_COLOR_NONE)
    case "COLOR_1": return v(EPOS2_COLOR_1)
    case "COLOR_2": return v(EPOS2_COLOR_2)
    case "COLOR_3": return v(EPOS2_COLOR_3)
    case "COLOR_4": return v(EPOS2_COLOR_4)
    default: return EPOS2_PARAM_DEFAULT
    }
  }

  static func tristate(_ value: Bool?) -> Int32 {
    switch value {
    case true?: return EPOS2_TRUE
    case false?: return EPOS2_FALSE
    case nil: return EPOS2_PARAM_DEFAULT
    }
  }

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
}
