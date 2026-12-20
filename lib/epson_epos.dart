/// Flutter plugin for Epson printers and POS devices, built on the Epson ePOS2
/// SDK (Android and iOS).
///
/// Start with [EpsonEpos.discover] to find devices, then connect with
/// [EpsonPrinter.connect] (or another device's `connect`) and print with
/// [EpsonPrintCommand]. See the README for an overview.
///
/// @docImport 'src/printer.dart';
library;

export 'src/constants.g.dart';
export 'src/printer.dart';
