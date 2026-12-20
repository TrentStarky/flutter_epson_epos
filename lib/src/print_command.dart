part of 'printer.dart';

/// Builds the commands of a print job, for [EpsonPrinter.print],
/// [EpsonHybridPrinter.print] and [EpsonLfcPrinter.print].
///
/// Each method returns one command; collect them in a list, in order:
///
/// ```dart
/// const c = EpsonPrintCommand();
/// await printer.print([
///   c.addTextAlign(EpsonAlign.center),
///   c.addTextStyle(bold: true),
///   c.addText('Receipt #42\n'),
///   c.addTextStyle(),
///   c.addQrCode('https://example.com/r/42'),
///   c.addFeedLine(2),
///   c.addCut(EpsonCutType.cutFeed),
/// ]);
/// ```
///
/// The methods mirror the Epson ePOS2 SDK's `add*` methods and take the same
/// values. An optional argument left null uses the SDK's default
/// (`PARAM_DEFAULT`), unless its documentation says otherwise.
///
/// Not every printer supports every command or value: Epson's user's manual lists
/// what each model supports. An unsupported command usually prints nothing rather
/// than failing, so check new layouts on the printer itself
/// (`docs/TEST_MATRIX.md` records what was checked on which model).
///
/// A command with an invalid value makes the whole job fail with
/// `INVALID_COMMAND`; the message names the command's position and the SDK error
/// (for example `ERR_PARAM`).
class EpsonPrintCommand {
  /// The builder; it holds no state, so one instance serves every call.
  const EpsonPrintCommand();

  // --- Text -----------------------------------------------------------------

  /// Prints [text]. Include `\n` to end the line; text without one is printed
  /// when a later command ends the line (or at the end of the job).
  Map<String, dynamic> addText(String text) => {'id': 'appendText', 'value': text};

  /// Alignment of the following lines.
  Map<String, dynamic> addTextAlign(EpsonAlign align) => {'id': 'addTextAlign', 'value': align.sdkName};

  /// Font of the following text. Most printers have fonts A and B; some have C
  /// to E.
  Map<String, dynamic> addTextFont(EpsonFont font) => {'id': 'addTextFont', 'value': font.sdkName};

  /// Smooths the edges of enlarged text ([addTextSize] above 1).
  Map<String, dynamic> addTextSmooth(bool smooth) => {'id': 'addTextSmooth', 'value': smooth};

  /// Character scale of the following text: [width] and [height] are each 1-8.
  Map<String, dynamic> addTextSize(int width, int height) =>
      {'id': 'addTextSize', 'width': width, 'height': height};

  /// Text attributes of the following text.
  ///
  /// An attribute left null is reset to its default (off, or the printer's first
  /// colour); it is not kept from earlier text. So `addTextStyle()` turns every
  /// attribute off. [color] needs a two-colour printer; most print only
  /// [EpsonColor.color1].
  Map<String, dynamic> addTextStyle({bool? reverse, bool? underline, bool? bold, EpsonColor? color}) => {
        'id': 'addTextStyle',
        'reverse': reverse,
        'ul': underline,
        'em': bold,
        'color': color?.sdkName,
      };

  /// Language (character set) of the following text. The printer must have the
  /// matching fonts, and must be connected with a matching [EpsonPrinterLang]
  /// for Chinese, Japanese, Korean or Thai.
  Map<String, dynamic> addTextLang(EpsonTextLang lang) => {'id': 'addTextLang', 'value': lang.sdkName};

  /// Prints the following text upside down ([rotate] true), or upright again.
  Map<String, dynamic> addTextRotate(bool rotate) => {'id': 'addTextRotate', 'value': rotate};

  /// Line spacing of the following lines, in dots (0-255).
  Map<String, dynamic> addLineSpace(int dots) => {'id': 'addLineSpace', 'value': dots};

  /// Moves the print position to [x] dots from the left margin (0-65535).
  Map<String, dynamic> addHPosition(int x) => {'id': 'addHPosition', 'value': x};

  // --- Paper feed and cut ---------------------------------------------------

  /// Feeds the paper [lines] lines (0-255).
  Map<String, dynamic> addFeedLine(int lines) => {'id': 'addFeedLine', 'value': lines};

  /// Feeds the paper [dots] dots (0-255).
  Map<String, dynamic> addFeedUnit(int dots) => {'id': 'addFeedUnit', 'value': dots};

  /// Feeds label or black-mark paper to [position]. Needs such paper, set up
  /// with [addLayout].
  Map<String, dynamic> addFeedPosition(EpsonFeedPosition position) =>
      {'id': 'addFeedPosition', 'value': position.sdkName};

  /// Cuts the paper. Most receipt printers do partial cuts only
  /// ([EpsonCutType.cutFeed], [EpsonCutType.cutNoFeed]).
  Map<String, dynamic> addCut(EpsonCutType type) => {'id': 'addCut', 'value': type.sdkName};

  /// Sets up label or black-mark paper. Sizes are in 0.1 mm: [width] is the
  /// paper width; the others default to 0, which means "not specified (auto)".
  Map<String, dynamic> addLayout(
    EpsonLayoutType type, {
    required int width,
    int? height,
    int? marginTop,
    int? marginBottom,
    int? offsetCut,
    int? offsetLabel,
  }) =>
      {
        'id': 'addLayout',
        'type': type.sdkName,
        'width': width,
        'height': height,
        'marginTop': marginTop,
        'marginBottom': marginBottom,
        'offsetCut': offsetCut,
        'offsetLabel': offsetLabel,
      };

  // --- Graphics -------------------------------------------------------------

  /// Prints an image ([image]: the bytes of a PNG or JPEG file).
  ///
  /// Prints the [width] x [height] pixel area of the image whose top-left
  /// corner is [x], [y]; the area must lie inside the image. These are pixels of
  /// the image, not a position on paper: one pixel prints as one dot (an 80 mm
  /// printer has 576 dots per line at 203 dpi).
  ///
  /// [mode] selects black and white ([EpsonImageMode.mono], the default),
  /// [EpsonImageMode.monoHighDensity] or 16 grey levels
  /// ([EpsonImageMode.gray16], on printers that support it). [halftone] is how
  /// grey turns into dots, [brightness] (0.1-10.0, default 1.0) lightens or
  /// darkens the image, and [compress] how it is sent.
  Map<String, dynamic> addImage(
    Uint8List image, {
    required int width,
    required int height,
    int x = 0,
    int y = 0,
    EpsonColor? color,
    EpsonImageMode? mode,
    EpsonHalftone? halftone,
    double? brightness,
    EpsonCompress? compress,
  }) =>
      {
        'id': 'addImage',
        'value': base64Encode(image),
        'width': width,
        'height': height,
        'posX': x,
        'posY': y,
        if (color != null) 'color': color.sdkName,
        if (mode != null) 'mode': mode.sdkName,
        if (halftone != null) 'halftone': halftone.sdkName,
        if (brightness != null) 'brightness': brightness,
        if (compress != null) 'compress': compress.sdkName,
      };

  /// Prints a logo stored in the printer's memory (NV graphics) under the key
  /// codes [key1] and [key2] (each 32-126). Only TM-U220 and TM-U330 printers
  /// use a single key: leave [key2] null for them only; other models reject it
  /// with `ERR_PARAM`. Prints nothing if no logo is stored under the keys.
  Map<String, dynamic> addLogo(int key1, [int? key2]) => {'id': 'addLogo', 'key1': key1, 'key2': key2};

  /// A one-dimensional barcode.
  ///
  /// [data] must suit [type] (for example 12 digits for EAN-13, which adds the
  /// check digit; CODE128 data starts with a code set such as `{B`). Data that
  /// doesn't suit the type is not reported as an error: the barcode is simply
  /// not printed. [hri] places the human-readable digits, in [font]. [width] is
  /// the module width in dots (2-6), [height] the bar height in dots (1-255);
  /// null keeps the printer's current setting.
  Map<String, dynamic> addBarcode(
    String data,
    EpsonBarcodeType type, {
    EpsonHri? hri,
    EpsonFont? font,
    int? width,
    int? height,
  }) =>
      {
        'id': 'addBarcode',
        'data': data,
        'type': type.sdkName,
        'hri': hri?.sdkName,
        'font': font?.sdkName,
        'width': width,
        'height': height,
      };

  /// A two-dimensional code (QR, PDF417, MaxiCode, DataMatrix, Aztec, GS1
  /// DataBar stacked).
  ///
  /// [level] is the error correction level: QR takes
  /// [EpsonSymbolLevel.levelL] to [EpsonSymbolLevel.levelH], PDF417
  /// [EpsonSymbolLevel.level0] to [EpsonSymbolLevel.level8]. Aztec codes take
  /// a percentage instead: pass [aztecLevelPercent] (5-95; the SDK's default is
  /// 23). Leave both null for MaxiCode, GS1 DataBar and DataMatrix.
  ///
  /// [width] and [height] are the module size in dots and [size] the maximum
  /// size (PDF417 codewords per row, the GS1 DataBar Expanded Stacked width; 0 =
  /// auto); the valid ranges depend on [type] and are listed in Epson's manual.
  /// Null keeps the printer's current setting.
  ///
  /// [data] may contain `\xnn` escapes for control characters (for example the
  /// GS separator `\x1d` in a MaxiCode mode 2 message); write them in a raw
  /// string: `r'123456789\x1d840\x1d001'`. As with barcodes, data that doesn't
  /// suit the type prints nothing.
  Map<String, dynamic> addSymbol(
    String data,
    EpsonSymbolType type, {
    EpsonSymbolLevel? level,
    int? aztecLevelPercent,
    int? width,
    int? height,
    int? size,
  }) =>
      {
        'id': 'addSymbol',
        'data': data,
        'type': type.sdkName,
        'level': aztecLevelPercent != null ? 'VALUE_$aztecLevelPercent' : level?.sdkName,
        'width': width,
        'height': height,
        'size': size,
      };

  /// A QR code (model 2) with error correction [level]; [size] is the module
  /// size in dots (3-16).
  Map<String, dynamic> addQrCode(
    String data, {
    EpsonSymbolLevel level = EpsonSymbolLevel.levelM,
    int size = 3,
  }) =>
      addSymbol(data, EpsonSymbolType.qrcodeModel2, level: level, width: size, height: size, size: 0);

  /// A horizontal ruled line from [x1] to [x2] dots. Not every printer supports
  /// ruled lines (the TM-m30 doesn't, for example); in page mode use
  /// [addPageLine].
  Map<String, dynamic> addHLine(int x1, int x2, {EpsonLineStyle? style}) =>
      {'id': 'addHLine', 'x1': x1, 'x2': x2, 'style': style?.sdkName};

  /// Starts a vertical ruled line at [x] dots, drawn beside the following lines
  /// until [addVLineEnd] with the same [lineId]. Same support as [addHLine].
  Map<String, dynamic> addVLineBegin(int x, {required String lineId, EpsonLineStyle? style}) =>
      {'id': 'addVLineBegin', 'x': x, 'lineId': lineId, 'style': style?.sdkName};

  /// Ends the vertical ruled line started by [addVLineBegin] with [lineId].
  Map<String, dynamic> addVLineEnd(String lineId) => {'id': 'addVLineEnd', 'lineId': lineId};

  // --- Page mode ------------------------------------------------------------

  /// Starts page mode: the following commands draw onto a page (set its size
  /// with [addPageArea]), which prints at [addPageEnd]. Lets text, lines and
  /// images be placed at any position and printed in any [addPageDirection].
  Map<String, dynamic> addPageBegin() => {'id': 'addPageBegin'};

  /// Ends page mode and prints the page.
  Map<String, dynamic> addPageEnd() => {'id': 'addPageEnd'};

  /// The page's print area, in dots: origin [x], [y] and size [width] x
  /// [height]. The width can't exceed the paper's printable width.
  Map<String, dynamic> addPageArea(int x, int y, int width, int height) =>
      {'id': 'addPageArea', 'x': x, 'y': y, 'width': width, 'height': height};

  /// The direction the page prints in (rotates the whole page).
  Map<String, dynamic> addPageDirection(EpsonDirection direction) =>
      {'id': 'addPageDirection', 'value': direction.sdkName};

  /// Moves the drawing position to [x], [y] dots in the page area. Text is
  /// placed with its baseline at [y].
  Map<String, dynamic> addPagePosition(int x, int y) => {'id': 'addPagePosition', 'x': x, 'y': y};

  /// A straight line from [x1], [y1] to [x2], [y2] dots on the page.
  Map<String, dynamic> addPageLine(int x1, int y1, int x2, int y2, {EpsonLineStyle? style}) =>
      {'id': 'addPageLine', 'x1': x1, 'y1': y1, 'x2': x2, 'y2': y2, 'style': style?.sdkName};

  /// A rectangle with corners [x1], [y1] and [x2], [y2] dots on the page.
  Map<String, dynamic> addPageRectangle(int x1, int y1, int x2, int y2, {EpsonLineStyle? style}) =>
      {'id': 'addPageRectangle', 'x1': x1, 'y1': y1, 'x2': x2, 'y2': y2, 'style': style?.sdkName};

  /// Prints what follows, until [addRotateEnd], rotated 90° (on printers that
  /// support it; the TM-m30 doesn't).
  Map<String, dynamic> addRotateBegin() => {'id': 'addRotateBegin'};

  /// Ends the rotation started by [addRotateBegin].
  Map<String, dynamic> addRotateEnd() => {'id': 'addRotateEnd'};

  // --- Hardware -------------------------------------------------------------

  /// Sends a pulse that opens the cash drawer connected to [drawer] for [time].
  Map<String, dynamic> addPulse({EpsonDrawer? drawer, EpsonPulse? time}) =>
      {'id': 'addPulse', 'drawer': drawer?.sdkName, 'time': time?.sdkName};

  /// Sounds the buzzer (on printers that have one) with [pattern], [repeat]
  /// times (0-255; 0 sounds until stopped); [cycle] is the cycle in ms
  /// (1000-25500).
  Map<String, dynamic> addSound({EpsonSoundPattern? pattern, int? repeat, int? cycle}) =>
      {'id': 'addSound', 'pattern': pattern?.sdkName, 'repeat': repeat, 'cycle': cycle};

  /// Sends raw ESC/POS [bytes] as part of the job.
  Map<String, dynamic> addCommand(Uint8List bytes) => {'id': 'printRawData', 'value': bytes};
}
