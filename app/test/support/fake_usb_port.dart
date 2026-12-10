import 'dart:async';
import 'dart:typed_data';

import 'package:paynesh_pos/admin/printers_api.dart';
import 'package:paynesh_pos/bridge/usb_printer_port.dart';

/// A USB printer for bridge tests: answers status requests with [n1], [n2],
/// [n4] (null: no answer), [n4After] once print data arrived, and fails the
/// [failWrite]-th data write (1 = the first chunk).
class FakeUsbPort implements UsbPrinterPort {
  FakeUsbPort({this.devices = const [], this.isSupported = true, this.chooser = true});

  @override
  bool chooser;

  List<UsbPrinterDevice> devices;
  bool isSupported;
  UsbPrinterDevice? toRequest;
  bool connected = true;

  int? n1 = 0x12;
  int? n2 = 0x12;
  int? n4 = 0x12;
  int? n4After;
  int? failWrite;
  Completer<void>? blockDataWrite;
  Completer<void>? dataWriteStarted;
  int closed = 0;

  /// Print data received (without status requests).
  final printed = BytesBuilder();
  int dataWrites = 0;
  int opened = 0;

  @override
  bool get supported => isSupported;

  @override
  String get unsupportedHint => 'USB printers need Chrome or Edge on a computer, or the Android app.';

  @override
  Future<List<UsbPrinterDevice>> list() async => devices;

  @override
  Future<UsbPrinterDevice?> requestNew() async {
    final d = toRequest;
    if (d != null) devices = [...devices, d];
    return d;
  }

  @override
  Future<UsbPrinterConnection> open(UsbIdentity identity) async {
    if (!connected) throw StateError('not connected');
    opened++;
    return _FakeConnection(this);
  }
}

class _FakeConnection implements UsbPrinterConnection {
  _FakeConnection(this.port);

  final FakeUsbPort port;
  int? _pending;

  @override
  Future<void> write(Uint8List bytes) async {
    if (!port.connected) throw StateError('disconnected');
    if (bytes.length == 3 && bytes[0] == 0x10 && bytes[1] == 0x04) {
      _pending = switch (bytes[2]) {
        1 => port.n1,
        2 => port.n2,
        _ => port.dataWrites > 0 && port.n4After != null ? port.n4After : port.n4,
      };
      return;
    }
    port.dataWrites++;
    port.dataWriteStarted?.complete();
    await port.blockDataWrite?.future;
    if (port.failWrite == port.dataWrites) {
      port.connected = false;
      throw StateError('transfer failed');
    }
    port.printed.add(bytes);
  }

  @override
  Future<int?> readByte(Duration timeout) async {
    final b = _pending;
    _pending = null;
    return b;
  }

  @override
  Future<void> close() async => port.closed++;
}
