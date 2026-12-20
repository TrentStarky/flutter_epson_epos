package com.tlt.epson_epos

import android.util.Log
import com.epson.epos2.barcodescanner.BarcodeScanner
import com.epson.epos2.cashchanger.CashChanger
import com.epson.epos2.cat.AuthorizeResult
import com.epson.epos2.cat.CashDepositResult
import com.epson.epos2.cat.Cat
import com.epson.epos2.cat.DirectIOResult
import com.epson.epos2.linedisplay.LineDisplay
import com.epson.epos2.msr.Msr
import com.epson.epos2.printer.HybridPrinter
import com.epson.epos2.printer.HybridPrinterStatusInfo
import com.epson.epos2.printer.LFCPrinter
import com.epson.epos2.printer.LFCPrinterStatusInfo
import com.epson.epos2.printer.Printer
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

// ---------------------------------------------------------------------------
// Line display (customer display)
// ---------------------------------------------------------------------------

private const val REGISTER_WAIT_MS = 330_000L

internal class LineDisplaySession(handle: String, val display: LineDisplay, emit: (EposEventMessage) -> Unit) :
  DeviceSession(handle, emit) {

  init {
    display.setReceiveEventListener { _, code -> deliver(RECEIVE, code) }
    display.setConnectionEventListener(connectionListener())
  }

  override fun sdkDisconnect() = display.disconnect()

  override fun detachListeners() {
    display.clearCommandBuffer()
    display.setReceiveEventListener(null)
    display.setConnectionEventListener(null)
  }

  override fun connection(): Int = display.status?.connection ?: Printer.UNKNOWN
  override val admin: String? get() = display.admin
  override val location: String? get() = display.location

  suspend fun connect(target: String, timeoutMs: Long?) = connect { display.connect(target, sdkTimeout(timeoutMs)) }

  suspend fun send(commands: List<Map<String, Any?>>) = op {
    try {
      DisplayCommandApplier(display).applyAll(commands)
      // Registering an image can take up to 320 s (manual); everything else uses the normal wait.
      val registering = commands.any { it["id"] == "registerDownloadImage" }
      val waitMs = if (registering) REGISTER_WAIT_MS else callbackWaitMs(null)
      val code = request<Int>(RECEIVE, waitMs, "show the data") { sdkCall { display.sendData() } }
      if (!Consts.isSuccess(code)) {
        throw FlutterError(Consts.codeName(code), "The display rejected the data: ${EpsonMappings.callbackCodeMessage(code)}")
      }
    } finally {
      display.clearCommandBuffer()
    }
  }

  private companion object {
    const val RECEIVE = "receive"
  }
}

// ---------------------------------------------------------------------------
// Barcode scanner and magnetic stripe reader: connect, then events.
// ---------------------------------------------------------------------------

internal class ScannerSession(handle: String, val scanner: BarcodeScanner, emit: (EposEventMessage) -> Unit) :
  DeviceSession(handle, emit) {

  init {
    scanner.setScanEventListener { _, data -> emit(ScanDataEventMessage(handle, data ?: "")) }
    scanner.setConnectionEventListener(connectionListener())
  }

  override fun sdkDisconnect() = scanner.disconnect()

  override fun detachListeners() {
    scanner.setScanEventListener(null)
    scanner.setConnectionEventListener(null)
  }

  override fun connection(): Int = scanner.status?.connection ?: Printer.UNKNOWN
  override val admin: String? get() = scanner.admin
  override val location: String? get() = scanner.location

  suspend fun connect(target: String, timeoutMs: Long?) = connect { scanner.connect(target, sdkTimeout(timeoutMs)) }
}

internal class MsrSession(handle: String, val msr: Msr, emit: (EposEventMessage) -> Unit) : DeviceSession(handle, emit) {
  init {
    msr.setDataEventListener { _, d ->
      if (d == null) return@setDataEventListener
      emit(
        MsrDataEventMessage(
          handle,
          MsrDataMessage(
            track1 = d.track1, track2 = d.track2, track4 = d.track4,
            accountNumber = d.accountNumber, expirationData = d.expirationData,
            surname = d.surname, firstName = d.firstName, middleInitial = d.middleInitial,
            title = d.title, serviceCode = d.serviceCode,
            track1Dd = d.track1_dd, track2Dd = d.track2_dd,
          )
        )
      )
    }
    msr.setConnectionEventListener(connectionListener())
  }

  override fun sdkDisconnect() = msr.disconnect()

  override fun detachListeners() {
    msr.setDataEventListener(null)
    msr.setConnectionEventListener(null)
  }

  override fun connection(): Int = msr.stauts?.connection ?: Printer.UNKNOWN
  override val admin: String? get() = msr.admin
  override val location: String? get() = msr.location

  suspend fun connect(target: String, timeoutMs: Long?) = connect { msr.connect(target, sdkTimeout(timeoutMs)) }
}

// ---------------------------------------------------------------------------
// Cash changer
// ---------------------------------------------------------------------------

internal class CashChangerSession(handle: String, val changer: CashChanger, emit: (EposEventMessage) -> Unit) :
  DeviceSession(handle, emit) {

  init {
    changer.setCashCountEventListener { _, code, data -> deliver(COUNT, code to counts(data)) }
    changer.setDepositEventListener { _, code, status, amount, data ->
      val deposit = CashDepositMessage(
        code = Consts.name("cchangerCode", code),
        status = Consts.name("depositStatus", status),
        amount = amount.toLong(),
        counts = counts(data),
      )
      emit(CashDepositEventMessage(handle, deposit))
      if (status == CashChanger.STATUS_END || status == CashChanger.STATUS_ERR) deliver(DEPOSIT_END, deposit)
    }
    changer.setDispenseEventListener { _, code -> deliver(DISPENSE, code) }
    changer.setCollectEventListener { _, code -> deliver(COLLECT, code) }
    changer.setCommandReplyEventListener { _, code, data -> deliver(COMMAND, code to (data ?: ByteArray(0))) }
    changer.setDirectIOCommandReplyEventListener { _, code, command, data, string ->
      deliver(
        DIRECT_IO,
        DirectIOReplyMessage(Consts.name("cchangerCode", code), command.toLong(), data.toLong(), string)
      )
    }
    changer.setDirectIOEventListener { _, eventNumber, data, string ->
      emit(DirectIOEventMessage(handle, eventNumber.toLong(), data.toLong(), string))
    }
    changer.setStatusUpdateEventListener { _, status ->
      emit(DeviceStatusUpdateEventMessage(handle, Consts.name("cchangerSue", status)))
    }
    changer.setStatusChangeEventListener { _, code, status ->
      emit(
        CashStatusChangeEventMessage(
          handle,
          Consts.name("cchangerCode", code),
          (status ?: emptyMap()).mapValues { (_, v) -> Consts.name("cashUnitStatus", v ?: Printer.UNKNOWN) },
        )
      )
    }
    changer.setConfigChangeEventListener { _, code -> deliver(CONFIG, code) }
    changer.setOpenDrawerEventListener { _, code -> emit(CashChangerDrawerEventMessage(handle, Consts.name("cchangerCode", code))) }
    changer.setConnectionEventListener(connectionListener())
  }

  override fun sdkDisconnect() = changer.disconnect()

  override fun detachListeners() {
    changer.setCashCountEventListener(null)
    changer.setDepositEventListener(null)
    changer.setDispenseEventListener(null)
    changer.setCollectEventListener(null)
    changer.setCommandReplyEventListener(null)
    changer.setDirectIOCommandReplyEventListener(null)
    changer.setDirectIOEventListener(null)
    changer.setStatusUpdateEventListener(null)
    changer.setStatusChangeEventListener(null)
    changer.setConfigChangeEventListener(null)
    changer.setOpenDrawerEventListener(null)
    changer.setConnectionEventListener(null)
  }

  override fun connection(): Int = changer.status?.connection ?: Printer.UNKNOWN
  override val admin: String? get() = changer.admin
  override val location: String? get() = changer.location
  val oposErrorCode: Int get() = changer.oposErrorCode

  suspend fun connect(target: String, timeoutMs: Long?) = connect { changer.connect(target, sdkTimeout(timeoutMs)) }

  private fun check(code: Int, what: String) {
    if (code != com.epson.epos2.cashchanger.Epos2CallbackCode.CODE_SUCCESS) {
      val name = Consts.name("cchangerCode", code)
      val opos = if (code == com.epson.epos2.cashchanger.Epos2CallbackCode.CODE_ERR_OPOSCODE) " (OPOS error ${changer.oposErrorCode})" else ""
      throw FlutterError(name, "Could not $what: $name$opos.")
    }
  }

  suspend fun readCashCount(): Map<String, Long> = op {
    val (code, counts) = request<Pair<Int, Map<String, Long>>>(COUNT, WAIT_MS, "count the cash") { sdkCall { changer.readCashCount() } }
    check(code, "count the cash")
    counts
  }

  suspend fun beginDeposit() = op { sdkCall { changer.beginDeposit() } }
  suspend fun pauseDeposit() = op { sdkCall { changer.pauseDeposit() } }
  suspend fun restartDeposit() = op { sdkCall { changer.restartDeposit() } }

  suspend fun endDeposit(config: String): CashDepositMessage = op {
    val c = Consts.value("depositConfig", config)
    request<CashDepositMessage>(DEPOSIT_END, WAIT_MS, "finish the deposit") { sdkCall { changer.endDeposit(c) } }
  }

  suspend fun dispenseChange(amount: Long) = op {
    check(request(DISPENSE, WAIT_MS, "dispense change") { sdkCall { changer.dispenseChange(amount.toInt()) } }, "dispense change")
  }

  suspend fun dispenseCash(counts: Map<String, Long>) = op {
    val data = counts.mapValues { it.value.toInt() }
    check(request(DISPENSE, WAIT_MS, "dispense cash") { sdkCall { changer.dispenseCash(data) } }, "dispense cash")
  }

  suspend fun collectCash(type: String) = op {
    val t = Consts.value("collect", type)
    check(request(COLLECT, WAIT_MS, "collect the cash") { sdkCall { changer.collectCash(t) } }, "collect the cash")
  }

  suspend fun openDrawer() = op { sdkCall { changer.openDrawer() } }

  suspend fun sendCommand(data: ByteArray): ByteArray = op {
    val (code, reply) = request<Pair<Int, ByteArray>>(COMMAND, WAIT_MS, "answer the command") { sdkCall { changer.sendCommand(data) } }
    check(code, "send the command")
    reply
  }

  suspend fun sendDirectIO(command: Long, data: Long, string: String): DirectIOReplyMessage = op {
    request(DIRECT_IO, WAIT_MS, "answer the DirectIO command") {
      sdkCall { changer.sendDirectIOCommand(command.toInt(), data.toInt(), string) }
    }
  }

  suspend fun setCountMode(mode: String) = op {
    val m = Consts.value("countMode", mode)
    check(request(CONFIG, WAIT_MS, "change the count mode") { sdkCall { changer.setConfigCountMode(m) } }, "change the count mode")
  }

  suspend fun setLeftCash(coins: Long, bills: Long) = op {
    check(
      request(CONFIG, WAIT_MS, "change the cash to leave") { sdkCall { changer.setConfigLeftCash(coins.toInt(), bills.toInt()) } },
      "change the cash to leave",
    )
  }

  private companion object {
    const val COUNT = "count"
    const val DEPOSIT_END = "depositEnd"
    const val DISPENSE = "dispense"
    const val COLLECT = "collect"
    const val COMMAND = "command"
    const val DIRECT_IO = "directIO"
    const val CONFIG = "config"
    const val WAIT_MS = 120_000L

    fun counts(data: Map<String, Int?>?): Map<String, Long> =
      (data ?: emptyMap()).mapValues { (_, v) -> (v ?: 0).toLong() }
  }
}

// ---------------------------------------------------------------------------
// Payment terminal (CAT)
// ---------------------------------------------------------------------------

internal class CatSession(handle: String, val cat: Cat, emit: (EposEventMessage) -> Unit) : DeviceSession(handle, emit) {
  /**
   * How long a CAT call waits for its result. The terminal's own timeout defaults to none, so
   * the wait is effectively unbounded until [setTimeout]; disconnect or clearOutput end it.
   */
  @Volatile private var waitMs = NO_TIMEOUT_WAIT_MS

  /** Delivers a CAT result, or, if nothing is waiting any more, sends it as an event so a late payment result isn't lost. */
  private fun result(kind: String, value: CatResultMessage) {
    if (!deliver(kind, value)) {
      emit(CatResultEventMessage(handle, kind, value))
    }
  }

  init {
    cat.setAuthorizeSalesEventListener { _, code, seq, service, r -> result(AUTHORIZE, authorize(code, seq, service, r)) }
    cat.setAuthorizeVoidEventListener { _, code, seq, service, r -> result(AUTHORIZE, authorize(code, seq, service, r)) }
    cat.setAuthorizeRefundEventListener { _, code, seq, service, r -> result(AUTHORIZE, authorize(code, seq, service, r)) }
    cat.setAuthorizeCompletionEventListener { _, code, seq, service, r -> result(AUTHORIZE, authorize(code, seq, service, r)) }
    cat.setCashDepositEventListener { _, code, seq, service, r -> result(CASH_DEPOSIT, cashDeposit(code, seq, service, r)) }
    // The manual asks for one daily-log listener, the Ex one (it also carries the
    // additional security information); it answers accessDailyLog.
    cat.setAccessDailyLogExEventListener { _, code, seq, service, logs, asi ->
      deliver(
        DAILY_LOG,
        CatDailyLogResultMessage(
          result = base(code).copy(
            sequence = seq.toLong(), service = Consts.name("catService", service), additionalSecurityInformation = asi,
          ),
          logs = (logs ?: arrayListOf()).map {
            CatDailyLogMessage(it.kid, it.salesCount, it.salesAmount, it.voidCount, it.voidAmount)
          },
        )
      )
    }
    cat.setCheckCardEventListener { _, code, seq, service, r ->
      result(
        CHECK_CARD,
        base(code).copy(
          sequence = seq.toLong(),
          service = Consts.name("catService", service),
          accountNumber = r?.accountNumber,
          settledAmount = r?.settledAmount?.toLong(),
          slipNumber = r?.slipNumber,
          kid = r?.kid,
          approvalCode = r?.approvalCode,
          transactionNumber = r?.transactionNumber,
          paymentCondition = r?.paymentCondition?.let { Consts.name("paymentCondition", it) },
          transactionType = r?.transactionType,
          additionalSecurityInformation = r?.additionalSecurityInformation,
          balance = r?.balance?.toLong(),
        )
      )
    }
    cat.setDirectIOCommandReplyEventListener { _, code, command, data, string, seq, service, r ->
      deliver(
        DIRECT_IO,
        DirectIOReplyMessage(
          code = Consts.name("catCode", code),
          command = command.toLong(),
          data = data.toLong(),
          string = string,
          sequence = seq.toLong(),
          service = Consts.name("catService", service),
          result = r?.let { directIO(code, it) },
        )
      )
    }
    cat.setCheckConnectionEventListener { _, code, asi -> deliver(CHECK, base(code).copy(additionalSecurityInformation = asi)) }
    cat.setClearOutputEventListener { _, code, abortCode -> deliver(CLEAR, base(code).copy(abortCode = abortCode.toLong())) }
    cat.setScanCodeEventListener { _, code, asi -> deliver(SCAN_CODE, base(code).copy(additionalSecurityInformation = asi)) }
    cat.setScanDataEventListener { _, code, asi -> deliver(SCAN_DATA, base(code).copy(additionalSecurityInformation = asi)) }
    cat.setDirectIOEventListener { _, eventNumber, data, string ->
      emit(DirectIOEventMessage(handle, eventNumber.toLong(), data.toLong(), string))
    }
    cat.setStatusUpdateEventListener { _, status -> emit(DeviceStatusUpdateEventMessage(handle, Consts.name("catSue", status))) }
    cat.setConnectionEventListener(connectionListener())
  }

  override fun sdkDisconnect() = cat.disconnect()

  override fun detachListeners() {
    cat.setAuthorizeSalesEventListener(null)
    cat.setAuthorizeVoidEventListener(null)
    cat.setAuthorizeRefundEventListener(null)
    cat.setAuthorizeCompletionEventListener(null)
    cat.setCashDepositEventListener(null)
    cat.setAccessDailyLogEventListener(null)
    cat.setAccessDailyLogExEventListener(null)
    cat.setCheckCardEventListener(null)
    cat.setDirectIOCommandReplyEventListener(null)
    cat.setCheckConnectionEventListener(null)
    cat.setClearOutputEventListener(null)
    cat.setScanCodeEventListener(null)
    cat.setScanDataEventListener(null)
    cat.setDirectIOEventListener(null)
    cat.setStatusUpdateEventListener(null)
    cat.setConnectionEventListener(null)
  }

  override fun connection(): Int = cat.stauts?.connection ?: Printer.UNKNOWN
  override val admin: String? get() = cat.admin
  override val location: String? get() = cat.location
  val oposErrorCode: Int get() = cat.oposErrorCode

  suspend fun connect(target: String, timeoutMs: Long?) = connect { cat.connect(target, sdkTimeout(timeoutMs)) }

  suspend fun authorize(kind: String, r: CatAuthorizeMessage): CatResultMessage = op {
    val service = Consts.value("catService", r.service)
    val full = r.amount != null || r.tax != null || r.additionalSecurityInformation != null
    val total = r.totalAmount.toInt()
    val seq = r.sequence.toInt()
    val tax = r.tax?.toInt() ?: 0
    // totalAmount includes tax, so the sales amount without it is the rest.
    val amount = r.amount?.toInt() ?: (total - tax)
    val asi = r.additionalSecurityInformation ?: ""
    request(AUTHORIZE, waitMs, "authorize the payment") {
      sdkCall {
        when (kind) {
          "sales" -> if (full) cat.authorizeSales(service, total, amount, tax, seq, asi) else cat.authorizeSales(service, total, seq)
          "void" -> if (full) cat.authorizeVoid(service, total, amount, tax, seq, asi) else cat.authorizeVoid(service, total, seq)
          "refund" -> if (full) cat.authorizeRefund(service, total, amount, tax, seq, asi) else cat.authorizeRefund(service, total, seq)
          "completion" -> if (full) cat.authorizeCompletion(service, total, amount, tax, seq, asi) else cat.authorizeCompletion(service, total, seq)
          else -> throw FlutterError("INVALID_ARGUMENT", "Unknown authorize kind '$kind' (sales, void, refund or completion).")
        }
      }
    }
  }

  suspend fun cashDeposit(service: String, amount: Long, sequence: Long): CatResultMessage = op {
    val s = Consts.value("catService", service)
    request(CASH_DEPOSIT, waitMs, "deposit the cash") { sdkCall { cat.cashDeposit(s, amount.toInt(), sequence.toInt()) } }
  }

  suspend fun accessDailyLog(service: String, sequence: Long, type: String?, asi: String?): CatDailyLogResultMessage = op {
    val s = Consts.value("catService", service)
    request(DAILY_LOG, waitMs, "read the daily log") {
      sdkCall {
        if (type == null && asi == null) cat.accessDailyLog(s, sequence.toInt())
        else cat.accessDailyLog(s, sequence.toInt(), type ?: "", asi ?: "")
      }
    }
  }

  suspend fun sendDirectIO(command: Long, data: Long, string: String, service: String, asi: String?): DirectIOReplyMessage = op {
    val s = Consts.value("catService", service)
    request(DIRECT_IO, waitMs, "answer the DirectIO command") {
      sdkCall {
        if (asi == null) cat.sendDirectIOCommand(command.toInt(), data.toInt(), string, s)
        else cat.sendDirectIOCommand(command.toInt(), data.toInt(), string, s, asi)
      }
    }
  }

  suspend fun checkCard(service: String, sequence: Long, asi: String?): CatResultMessage = op {
    val s = Consts.value("catService", service)
    request(CHECK_CARD, waitMs, "read the card") { sdkCall { cat.checkCard(s, sequence.toInt(), asi ?: "") } }
  }

  suspend fun checkConnection(asi: String?): CatResultMessage = op {
    request(CHECK, waitMs, "check the connection") { sdkCall { cat.checkConnection(asi ?: "") } }
  }

  /** Aborts the running operation, so it doesn't wait for it. */
  suspend fun clearOutput(): CatResultMessage = withContext(Dispatchers.IO) {
    request(CLEAR, waitMs, "clear the output") { sdkCall { cat.clearOutput() } }
  }

  suspend fun scanCode(): CatResultMessage = op {
    request(SCAN_CODE, waitMs, "scan a code") { sdkCall { cat.scanCode() } }
  }

  suspend fun scanData(command: Long, string: String): CatResultMessage = op {
    request(SCAN_DATA, waitMs, "scan data") { sdkCall { cat.scanData(command.toInt(), string) } }
  }

  suspend fun setTrainingMode(enabled: Boolean) = op { sdkCall { cat.trainingMode = bool(enabled) } }

  suspend fun trainingMode(): Boolean = op { cat.trainingMode == Printer.TRUE }

  suspend fun setTimeout(timeoutMs: Long) = op {
    sdkCall { cat.timeout = timeoutMs.toInt() }
    // 0 or -1 mean "no timeout" to the terminal.
    waitMs = if (timeoutMs > 0) timeoutMs + CALLBACK_MARGIN_MS else NO_TIMEOUT_WAIT_MS
  }

  private fun base(code: Int): CatResultMessage {
    val ok = code == com.epson.epos2.cat.Epos2CallbackCode.CODE_SUCCESS
    return CatResultMessage(
      success = ok,
      code = Consts.name("catCode", code),
      oposErrorCode = if (code == com.epson.epos2.cat.Epos2CallbackCode.CODE_ERR_OPOSCODE) cat.oposErrorCode.toLong() else null,
    )
  }

  private fun authorize(code: Int, seq: Int, service: Int, r: AuthorizeResult?) = base(code).copy(
    sequence = seq.toLong(),
    service = Consts.name("catService", service),
    accountNumber = r?.accountNumber,
    settledAmount = r?.settledAmount?.toLong(),
    slipNumber = r?.slipNumber,
    kid = r?.kid,
    approvalCode = r?.approvalCode,
    transactionNumber = r?.transactionNumber,
    paymentCondition = r?.paymentCondition?.let { Consts.name("paymentCondition", it) },
    voidSlipNumber = r?.voidSlipNumber,
    transactionType = r?.transactionType,
    additionalSecurityInformation = r?.additionalSecurityInformation,
    balance = r?.balance?.toLong(),
  )

  private fun cashDeposit(code: Int, seq: Int, service: Int, r: CashDepositResult?) = base(code).copy(
    sequence = seq.toLong(),
    service = Consts.name("catService", service),
    accountNumber = r?.accountNumber,
    slipNumber = r?.slipNumber,
    paymentCondition = r?.paymentCondition?.let { Consts.name("paymentCondition", it) },
    additionalSecurityInformation = r?.additionalSecurityInformation,
    balance = r?.balance?.toLong(),
  )

  private fun directIO(code: Int, r: DirectIOResult) = base(code).copy(
    accountNumber = r.accountNumber,
    settledAmount = r.settledAmount.toLong(),
    slipNumber = r.slipNumber,
    transactionNumber = r.transactionNumber,
    paymentCondition = Consts.name("paymentCondition", r.paymentCondition),
    balance = r.balance.toLong(),
    additionalSecurityInformation = r.additionalSecurityInformation,
  )

  private companion object {
    const val AUTHORIZE = "authorize"
    const val CASH_DEPOSIT = "cashDeposit"
    const val DAILY_LOG = "dailyLog"
    const val DIRECT_IO = "directIO"
    const val CHECK = "check"
    const val CHECK_CARD = "checkCard"
    const val CLEAR = "clear"
    const val SCAN_CODE = "scanCode"
    const val SCAN_DATA = "scanData"
    const val NO_TIMEOUT_WAIT_MS = 24 * 60 * 60 * 1000L
    const val CALLBACK_MARGIN_MS = 30_000L
  }
}

// ---------------------------------------------------------------------------
// Hybrid printer (receipt + slip/validation/endorsement, MICR)
// ---------------------------------------------------------------------------

internal class HybridSession(handle: String, val printer: HybridPrinter, emit: (EposEventMessage) -> Unit) :
  PrinterLikeSession(handle, emit, HybridTarget(printer)) {

  init {
    printer.setReceiveEventListener { _, method, code, micr, status ->
      val result = hybridResult(method, code, micr, status)
      // Each result answers only its own method's call.
      if (!deliver(result.method, result)) Log.d(TAG, "Unrequested hybrid result: ${result.method} ${result.code}")
      // A successful cancel ends whatever was waiting for paper, if the SDK hasn't answered it already.
      if (method == HybridPrinter.METHOD_CANCELINSERTION && result.success) {
        for (waiting in INSERTION_METHODS) {
          val name = Consts.name("hybridMethod", waiting)
          deliver(name, result.copy(success = false, method = name, code = "CODE_CANCELED", message = "Waiting for the paper was cancelled."))
        }
      }
    }
    printer.setStatusChangeEventListener { _, event ->
      emit(PrinterStatusEventMessage(handle, Consts.name("hybridEvent", event)))
    }
    printer.setConnectionEventListener(connectionListener())
  }

  override fun sdkDisconnect() = printer.disconnect()

  override fun detachListeners() {
    printer.clearCommandBuffer()
    printer.setReceiveEventListener(null)
    printer.setStatusChangeEventListener(null)
    printer.setConnectionEventListener(null)
  }

  override fun connection(): Int = printer.status?.connection ?: Printer.UNKNOWN
  override val admin: String? get() = printer.admin
  override val location: String? get() = printer.location

  suspend fun connect(target: String, timeoutMs: Long?) = connect { printer.connect(target, sdkTimeout(timeoutMs)) }

  private suspend fun call(method: Int, timeoutMs: Long?, what: String, start: () -> Unit): HybridResultMessage =
    request(Consts.name("hybridMethod", method), callbackWaitMs(timeoutMs), what) { sdkCall { start() } }

  suspend fun print(commands: List<Map<String, Any?>>, timeoutMs: Long?) = op {
    withCommands(commands) {
      call(HybridPrinter.METHOD_SENDDATA, timeoutMs, "confirm the print job") { printer.sendData(sdkTimeout(timeoutMs)) }
    }
  }

  suspend fun status(): HybridStatusMessage = op { hybridStatus(printer.status) }

  suspend fun selectPaperType(type: String) = op {
    val t = Consts.value("paperType", type)
    sdkCall { printer.selectPaperType(t) }
  }

  suspend fun waitInsertion(timeoutMs: Long?) = op {
    call(HybridPrinter.METHOD_WAITINSERTION, timeoutMs, "detect the paper") { printer.waitInsertion(sdkTimeout(timeoutMs)) }
  }

  /**
   * Ends a pending [waitInsertion], [readMicr] or [cleanMicr] (they end with CODE_CANCELED).
   * Not under the op lock: it has to run while one of them waits.
   */
  suspend fun cancelInsertion(): HybridResultMessage = withContext(Dispatchers.IO) {
    call(HybridPrinter.METHOD_CANCELINSERTION, null, "cancel waiting for the paper") { printer.cancelInsertion() }
  }

  suspend fun ejectPaper() = op { call(HybridPrinter.METHOD_EJECTPAPER, null, "eject the paper") { printer.ejectPaper() } }

  suspend fun readMicr(font: String, timeoutMs: Long?) = op {
    val f = Consts.value("micrFont", font)
    call(HybridPrinter.METHOD_READMICRDATA, timeoutMs, "read the MICR data") { printer.readMicrData(f, sdkTimeout(timeoutMs)) }
  }

  suspend fun cleanMicr(timeoutMs: Long?) = op {
    call(HybridPrinter.METHOD_CLEANMICRREADER, timeoutMs, "clean the MICR reader") { printer.cleanMicrReader(sdkTimeout(timeoutMs)) }
  }

  suspend fun setWaitTime(ms: Long) = op { sdkCall { printer.waitTime = ms.toInt() } }

  suspend fun setMode40Cpl(enabled: Boolean) = op { sdkCall { printer.mode40Cpl = bool(enabled) } }

  companion object {
    /** Calls that wait for paper insertion and that cancelInsertion ends. */
    private val INSERTION_METHODS = listOf(
      HybridPrinter.METHOD_WAITINSERTION, HybridPrinter.METHOD_READMICRDATA, HybridPrinter.METHOD_CLEANMICRREADER,
    )

    fun hybridStatus(s: HybridPrinterStatusInfo?): HybridStatusMessage {
      fun v(group: String, value: Int?) = if (value == null) "UNKNOWN" else Consts.name(group, value)
      return HybridStatusMessage(
        connection = v("bool", s?.connection),
        online = v("bool", s?.online),
        coverOpen = v("bool", s?.coverOpen),
        paper = v("paper", s?.paper),
        paperFeed = v("bool", s?.paperFeed),
        panelSwitch = v("panelSwitch", s?.panelSwitch),
        waitOnline = v("bool", s?.waitOnline),
        drawer = v("drawerStatus", s?.drawer),
        errorStatus = v("printerError", s?.errorStatus),
        autoRecoverError = v("autoRecoverError", s?.autoRecoverError),
        insertionWaiting = v("insertionWaiting", s?.insertionWaiting),
        removalWaiting = v("removalWaiting", s?.removalWaiting),
        slipPaper = v("slipPaper", s?.slipPaper),
      )
    }

    fun hybridResult(method: Int, code: Int, micr: String?, status: HybridPrinterStatusInfo?): HybridResultMessage {
      val ok = Consts.isSuccess(code)
      return HybridResultMessage(
        success = ok,
        method = Consts.name("hybridMethod", method),
        code = Consts.codeName(code),
        message = if (ok) null else EpsonMappings.callbackCodeMessage(code),
        micrData = micr,
        status = status?.let { hybridStatus(it) },
      )
    }
  }
}

// ---------------------------------------------------------------------------
// Liner-free label printer
// ---------------------------------------------------------------------------

internal class LfcSession(handle: String, val printer: LFCPrinter, emit: (EposEventMessage) -> Unit) :
  PrinterLikeSession(handle, emit, LfcTarget(printer)) {

  init {
    printer.setSendCompleteEventListener { _, jobNumber, code, status ->
      val ok = Consts.isSuccess(code)
      val result = LfcSendResultMessage(
        success = ok,
        jobNumber = jobNumber.toLong(),
        code = Consts.codeName(code),
        message = if (ok) null else EpsonMappings.callbackCodeMessage(code),
        status = status?.let { lfcStatus(it) },
      )
      if (!deliver("send-$jobNumber", result)) Log.d(TAG, "Unrequested LFC send result for job $jobNumber")
    }
    printer.setPrintCompleteEventListener { _, jobNumber -> emit(LfcPrintCompleteEventMessage(handle, jobNumber.toLong())) }
    printer.setStatusChangeEventListener { _, event -> emit(PrinterStatusEventMessage(handle, Consts.name("lfcEvent", event))) }
  }

  override fun sdkDisconnect() = printer.disconnect()

  override fun detachListeners() {
    printer.clearCommandBuffer()
    printer.setSendCompleteEventListener(null)
    printer.setPrintCompleteEventListener(null)
    printer.setStatusChangeEventListener(null)
  }

  override fun connection(): Int = printer.status?.connection ?: Printer.UNKNOWN

  // LFCPrinter.getAdmin/getLocation are declared in ePOS2.jar but missing from
  // libepos2.so (2.35.0 and 2.39.0, every ABI): calling them throws UnsatisfiedLinkError.
  // iOS has no such calls either.
  override val admin: String? get() = null
  override val location: String? get() = null

  suspend fun connect(target: String, timeoutMs: Long?) = connect { printer.connect(target, sdkTimeout(timeoutMs)) }

  suspend fun print(commands: List<Map<String, Any?>>, jobNumber: Long, timeoutMs: Long?): LfcSendResultMessage = op {
    withCommands(commands) {
      request("send-$jobNumber", callbackWaitMs(timeoutMs), "accept the label") {
        sdkCall { printer.sendLFCData(sdkTimeout(timeoutMs), jobNumber.toInt()) }
      }
    }
  }

  suspend fun status(): PrinterStatusMessage = op { lfcStatus(printer.status) }

  companion object {
    fun lfcStatus(s: LFCPrinterStatusInfo?): PrinterStatusMessage {
      fun v(group: String, value: Int?) = if (value == null) "UNKNOWN" else Consts.name(group, value)
      return PrinterStatusMessage(
        connection = v("bool", s?.connection),
        online = v("bool", s?.online),
        coverOpen = v("bool", s?.coverOpen),
        paper = v("paper", s?.paper),
        paperFeed = v("bool", s?.paperFeed),
        panelSwitch = v("panelSwitch", s?.panelSwitch),
        waitOnline = v("bool", s?.waitOnline),
        drawer = v("drawerStatus", s?.drawer),
        errorStatus = v("printerError", s?.errorStatus),
        autoRecoverError = v("autoRecoverError", s?.autoRecoverError),
        buzzer = v("bool", s?.buzzer),
        adapter = v("bool", s?.adapter),
        batteryLevel = v("batteryLevel", s?.batteryLevel),
        removalWaiting = v("removalWaiting", s?.removalWaiting),
        paperTakenSensor = "UNKNOWN",
        unrecoverError = "UNKNOWN",
      )
    }
  }
}
