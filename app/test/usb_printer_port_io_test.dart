
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paynesh_pos/bridge/usb_printer_port_io.dart';

/// Change add-escpos-printers, task 6.2: the Dart side of the Android USB channel.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('paynesh/usb');
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'list' => [
          {'vendorId': 0x0dd4, 'productId': 0x0205, 'serial': 'S1', 'name': 'Custom TD80'},
          {'vendorId': 1, 'productId': 2, 'serial': null, 'name': null},
        ],
        'open' => 7,
        'read' => 0x12,
        _ => null,
      };
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  test('lists the USB printers the app reports', () async {
    final devices = await AndroidUsbPrinterPort().list();

    expect(devices, hasLength(2));
    expect(devices[0].identity, (vendorId: 0x0dd4, productId: 0x0205, serial: 'S1'));
    expect(devices[0].name, 'Custom TD80');
    expect(devices[1].identity.serial, isNull);
    expect(devices[1].name, 'USB printer');
  });

  test('opens by identity and moves bytes with the returned handle', () async {
    final c = await AndroidUsbPrinterPort().open((vendorId: 0x0dd4, productId: 0x0205, serial: 'S1'));
    await c.write(Uint8List.fromList([0x10, 0x04, 0x01]));
    final byte = await c.readByte(const Duration(milliseconds: 500));
    await c.close();

    expect(byte, 0x12);
    expect(calls.map((c) => c.method), ['open', 'write', 'read', 'close']);
    expect(calls[0].arguments, {'vendorId': 0x0dd4, 'productId': 0x0205, 'serial': 'S1'});
    expect(calls[1].arguments['handle'], 7);
    expect(calls[1].arguments['bytes'], [0x10, 0x04, 0x01]);
    expect(calls[2].arguments, {'handle': 7, 'timeoutMs': 500});
    expect(calls[3].arguments, {'handle': 7});
  });
}
