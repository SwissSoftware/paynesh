import 'dart:typed_data';

import '../admin/printers_api.dart' show UsbIdentity;
import 'usb_printer_port_stub.dart'
    if (dart.library.js_interop) 'usb_printer_port_web.dart'
    if (dart.library.io) 'usb_printer_port_io.dart'
    as platform;

/// A USB printer (interface class 7) connected to this device.
typedef UsbPrinterDevice = ({UsbIdentity identity, String name});

/// An open USB printer: bulk OUT for print data, bulk IN for status answers.
abstract class UsbPrinterConnection {
  /// Sends [bytes]; throws when the transfer fails.
  Future<void> write(Uint8List bytes);

  /// Reads one status byte; null when none comes within [timeout] or the
  /// printer has no IN endpoint.
  Future<int?> readByte(Duration timeout);

  Future<void> close();
}

/// USB access for the print bridge (change add-escpos-printers, design D9):
/// WebUSB in Chrome and Edge, USB host in the Android app, nothing elsewhere.
abstract class UsbPrinterPort {
  /// The implementation for the platform the app runs on.
  factory UsbPrinterPort.forPlatform() => platform.createUsbPrinterPort();

  /// Whether this device can print to USB printers.
  bool get supported;

  /// Why [supported] is false, for the hint on the printer page.
  String get unsupportedHint =>
      'USB printers need Chrome or Edge on a computer, or the Android app.';

  /// Whether a new printer must be allowed with [requestNew] before [list]
  /// shows it (the browser's chooser); Android lists every connected printer.
  bool get chooser;

  /// The USB printers this device may already use.
  Future<List<UsbPrinterDevice>> list();

  /// Asks the user to allow another USB printer (the browser's chooser on
  /// web, the permission dialog on Android); null when cancelled.
  Future<UsbPrinterDevice?> requestNew();

  /// Opens the printer with [identity]: by vendor, product, and serial, or the
  /// first with the same vendor and product when it has no serial. Throws when
  /// it is not connected.
  Future<UsbPrinterConnection> open(UsbIdentity identity);
}

/// Whether [device] is the printer with [identity] (design D9).
bool usbMatches(UsbIdentity device, UsbIdentity identity) =>
    device.vendorId == identity.vendorId &&
    device.productId == identity.productId &&
    (identity.serial == null || device.serial == identity.serial);
