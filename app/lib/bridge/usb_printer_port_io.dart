import 'dart:io';

import 'package:flutter/services.dart';

import '../admin/printers_api.dart' show UsbIdentity;
import 'usb_printer_port.dart';
import 'usb_printer_port_stub.dart';

/// USB host in the Android app (change add-escpos-printers, design D9); iOS
/// and others get the unsupported port.
UsbPrinterPort createUsbPrinterPort() => Platform.isAndroid ? AndroidUsbPrinterPort() : UnsupportedUsbPrinterPort();

/// Talks to `UsbPrinterChannel` in the Android app.
class AndroidUsbPrinterPort implements UsbPrinterPort {
  AndroidUsbPrinterPort([MethodChannel? channel]) : _channel = channel ?? const MethodChannel('paynesh/usb');

  final MethodChannel _channel;

  @override
  bool get supported => true;

  @override
  bool get chooser => false;

  @override
  String get unsupportedHint => '';

  @override
  Future<List<UsbPrinterDevice>> list() async {
    final devices = await _channel.invokeListMethod<Map<Object?, Object?>>('list') ?? const [];
    return [
      for (final d in devices)
        (
          identity: (vendorId: d['vendorId'] as int, productId: d['productId'] as int, serial: d['serial'] as String?),
          name: d['name'] as String? ?? 'USB printer',
        ),
    ];
  }

  /// Android lists every connected USB printer; permission is asked when one
  /// is opened, so there is nothing to choose here.
  @override
  Future<UsbPrinterDevice?> requestNew() async => null;

  @override
  Future<UsbPrinterConnection> open(UsbIdentity identity) async {
    final handle = await _channel.invokeMethod<int>('open', {
      'vendorId': identity.vendorId,
      'productId': identity.productId,
      'serial': identity.serial,
    });
    return _AndroidConnection(_channel, handle!);
  }
}

class _AndroidConnection implements UsbPrinterConnection {
  _AndroidConnection(this._channel, this._handle);

  final MethodChannel _channel;
  final int _handle;

  @override
  Future<void> write(Uint8List bytes) => _channel.invokeMethod('write', {'handle': _handle, 'bytes': bytes});

  @override
  Future<int?> readByte(Duration timeout) =>
      _channel.invokeMethod<int>('read', {'handle': _handle, 'timeoutMs': timeout.inMilliseconds});

  @override
  Future<void> close() => _channel.invokeMethod('close', {'handle': _handle});
}
