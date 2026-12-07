import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import '../admin/printers_api.dart' show UsbIdentity;
import 'usb_printer_port.dart';
import 'usb_printer_port_stub.dart';

/// WebUSB in Chrome and Edge (change add-escpos-printers, design D9); other
/// browsers get the unsupported port. Needs a secure context (HTTPS or
/// localhost).
UsbPrinterPort createUsbPrinterPort() {
  final navigator = web.window.navigator as JSObject;
  if (!navigator.has('usb') || !web.window.isSecureContext) return UnsupportedUsbPrinterPort();
  return WebUsbPrinterPort(navigator['usb'] as _Usb);
}

/// The USB interface class of printers.
const _printerClass = 7;

extension type _Usb._(JSObject _) implements JSObject {
  external JSPromise<JSArray<_UsbDevice>> getDevices();
  external JSPromise<_UsbDevice> requestDevice(JSObject options);
}

extension type _UsbDevice._(JSObject _) implements JSObject {
  external int get vendorId;
  external int get productId;
  external String? get serialNumber;
  external String? get productName;
  external String? get manufacturerName;
  external bool get opened;
  external _UsbConfiguration? get configuration;
  external JSArray<_UsbConfiguration> get configurations;
  external JSPromise<JSAny?> open();
  external JSPromise<JSAny?> close();
  external JSPromise<JSAny?> selectConfiguration(int value);
  external JSPromise<JSAny?> claimInterface(int number);
  external JSPromise<JSAny?> releaseInterface(int number);
  external JSPromise<_OutResult> transferOut(int endpoint, JSUint8Array data);
  external JSPromise<_InResult> transferIn(int endpoint, int length);
}

extension type _UsbConfiguration._(JSObject _) implements JSObject {
  external int get configurationValue;
  external JSArray<_UsbInterface> get interfaces;
}

extension type _UsbInterface._(JSObject _) implements JSObject {
  external int get interfaceNumber;
  external _UsbAlternate get alternate;
  external JSArray<_UsbAlternate> get alternates;
}

extension type _UsbAlternate._(JSObject _) implements JSObject {
  external int get interfaceClass;
  external JSArray<_UsbEndpoint> get endpoints;
}

extension type _UsbEndpoint._(JSObject _) implements JSObject {
  external int get endpointNumber;
  external String get direction;
  external String get type;
}

extension type _OutResult._(JSObject _) implements JSObject {
  external String get status;
  external int get bytesWritten;
}

extension type _InResult._(JSObject _) implements JSObject {
  external String get status;
  external JSDataView? get data;
}

UsbIdentity _identity(_UsbDevice d) {
  final serial = d.serialNumber;
  return (vendorId: d.vendorId, productId: d.productId, serial: serial == null || serial.isEmpty ? null : serial);
}

String _name(_UsbDevice d) =>
    [d.manufacturerName, d.productName].whereType<String>().where((s) => s.isNotEmpty).join(' ').trim();

bool _isPrinter(_UsbDevice d) {
  for (final config in d.configurations.toDart) {
    for (final iface in config.interfaces.toDart) {
      if (iface.alternates.toDart.any((a) => a.interfaceClass == _printerClass)) return true;
    }
  }
  return false;
}

class WebUsbPrinterPort implements UsbPrinterPort {
  // ignore: library_private_types_in_public_api
  WebUsbPrinterPort(this._usb);

  final _Usb _usb;

  @override
  bool get supported => true;

  @override
  bool get chooser => true;

  @override
  String get unsupportedHint => '';

  UsbPrinterDevice _device(_UsbDevice d) {
    final name = _name(d);
    return (identity: _identity(d), name: name.isEmpty ? 'USB printer' : name);
  }

  @override
  Future<List<UsbPrinterDevice>> list() async {
    final devices = (await _usb.getDevices().toDart).toDart;
    return [for (final d in devices) if (_isPrinter(d)) _device(d)];
  }

  @override
  Future<UsbPrinterDevice?> requestNew() async {
    final options = {
      'filters': [
        {'classCode': _printerClass},
      ],
    }.jsify()! as JSObject;
    try {
      return _device(await _usb.requestDevice(options).toDart);
    } catch (_) {
      // The admin closed the chooser without choosing.
      return null;
    }
  }

  @override
  Future<UsbPrinterConnection> open(UsbIdentity identity) async {
    final devices = (await _usb.getDevices().toDart).toDart.where(_isPrinter);
    final device = devices.where((d) => usbMatches(_identity(d), identity)).firstOrNull;
    if (device == null) throw StateError('USB printer not connected');
    if (!device.opened) await device.open().toDart;
    if (device.configuration == null) await device.selectConfiguration(1).toDart;
    final config = device.configuration!;
    for (final iface in config.interfaces.toDart) {
      final alt = iface.alternate;
      if (alt.interfaceClass != _printerClass) continue;
      final endpoints = alt.endpoints.toDart.where((e) => e.type == 'bulk');
      final out = endpoints.where((e) => e.direction == 'out').firstOrNull;
      if (out == null) continue;
      final inEndpoint = endpoints.where((e) => e.direction == 'in').firstOrNull;
      await device.claimInterface(iface.interfaceNumber).toDart;
      return _WebUsbConnection(device, iface.interfaceNumber, out.endpointNumber, inEndpoint?.endpointNumber);
    }
    throw StateError('No printer interface on this USB device');
  }
}

class _WebUsbConnection implements UsbPrinterConnection {
  _WebUsbConnection(this._device, this._interface, this._out, this._in);

  final _UsbDevice _device;
  final int _interface;
  final int _out;
  final int? _in;

  /// A read that did not finish in time stays pending and answers the next
  /// read, so a late status byte is not mistaken for a later answer.
  Future<_InResult>? _pendingIn;

  @override
  Future<void> write(Uint8List bytes) async {
    final result = await _device.transferOut(_out, bytes.toJS).toDart;
    if (result.status != 'ok' || result.bytesWritten != bytes.length) {
      throw StateError('USB transfer ${result.status}');
    }
  }

  @override
  Future<int?> readByte(Duration timeout) async {
    final endpoint = _in;
    if (endpoint == null) return null;
    final pending = _pendingIn ??= _device.transferIn(endpoint, 64).toDart;
    final _InResult result;
    try {
      result = await pending.timeout(timeout);
    } on TimeoutException {
      return null;
    }
    _pendingIn = null;
    final data = result.data?.toDart;
    if (result.status != 'ok' || data == null || data.lengthInBytes == 0) return null;
    return data.getUint8(data.lengthInBytes - 1);
  }

  @override
  Future<void> close() async {
    try {
      await _device.releaseInterface(_interface).toDart;
      await _device.close().toDart;
    } catch (_) {}
  }
}
