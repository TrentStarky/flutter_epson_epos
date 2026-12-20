package com.tlt.epson_epos

import com.epson.epos2.Epos2CallbackCode
import com.epson.epos2.Epos2Exception
import com.epson.epos2.printer.Printer

/**
 * Converts between ePOS2 constant names (what crosses the platform channel) and this
 * platform's SDK values, using the tables in EposConstants.g.kt.
 */
internal object Consts {
  private val reverse: Map<String, Map<Int, String>> by lazy {
    EposConstants.groups.mapValues { (_, byName) ->
      // Sorted, so a value shared by two names always resolves to the same one.
      byName.entries.sortedBy { it.key }.reversed().associate { it.value to it.key }
    }
  }

  /**
   * The SDK value for [name] in [group]. "VALUE_<n>" (what [name] gives for a value
   * this plugin doesn't know) passes <n> through. Throws UNKNOWN_CONSTANT otherwise.
   */
  fun value(group: String, name: String): Int =
    EposConstants.groups[group]?.get(name)
      ?: name.removePrefix("VALUE_").takeIf { name.startsWith("VALUE_") }?.toIntOrNull()
      ?: throw FlutterError("UNKNOWN_CONSTANT", "'$name' is not a known $group constant.")

  /** Like [value], but `null` gives [default] (usually PARAM_DEFAULT). */
  fun value(group: String, name: Any?, default: Int): Int =
    if (name == null) default else value(group, name.toString())

  /** The name for an SDK value: its [group] name, "UNKNOWN", or "VALUE_<n>". */
  fun name(group: String, value: Int): String =
    reverse[group]?.get(value)
      ?: if (value == Printer.UNKNOWN) "UNKNOWN" else "VALUE_$value"

  fun series(name: String): Int = EposConstants.groups["series"]?.get(name)
    ?: throw FlutterError(
      "UNKNOWN_CONSTANT",
      "Unknown printer series '$name'. Pass a supported EpsonPrinterSeries (e.g. TM_T88)."
    )

  /** "ERR_PARAM", ... (names are the full SDK names). */
  fun errorName(status: Int): String = name("errorStatus", status)

  /** "CODE_SUCCESS", ... */
  fun codeName(code: Int): String = name("callbackCode", code)

  /** A PlatformException-shaped error for an SDK exception. */
  fun error(e: Epos2Exception, message: String? = null): FlutterError {
    val code = errorName(e.errorStatus)
    return FlutterError(code, message ?: "Epson SDK error $code")
  }

  fun isSuccess(code: Int) = code == Epos2CallbackCode.CODE_SUCCESS
  fun isProcessing(e: Epos2Exception) = e.errorStatus == Epos2Exception.ERR_PROCESSING
}
