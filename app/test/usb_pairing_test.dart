import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paynesh_pos/admin/printers_api.dart';
import 'package:paynesh_pos/admin/printers_screen.dart';
import 'package:paynesh_pos/api/api_client.dart';
import 'package:paynesh_pos/auth/token_store.dart';
import 'package:paynesh_pos/bridge/bridge_store.dart';

import 'support/fake_backend.dart';
import 'support/fake_usb_port.dart';

/// Change add-escpos-printers, task 6.3; spec print-bridge "Pair a USB printer
/// with a device".
void main() {
  const td80 = (identity: (vendorId: 0x0dd4, productId: 0x0205, serial: 'TD1'), name: 'Custom TD80');
  const other = (identity: (vendorId: 0x04b8, productId: 0x0202, serial: null), name: 'Epson TM-T20');

  late FakeBackend backend;
  late InMemoryBridgeStore store;
  late int bridgeOpened;

  setUp(() {
    backend = FakeBackend()..addStaff('boss', 'admin', '1111');
    backend.sessions['t'] = backend.staff.first;
    store = InMemoryBridgeStore();
    bridgeOpened = 0;
  });

  Future<void> show(WidgetTester tester, FakeUsbPort port) async {
    await tester.pumpWidget(
      MaterialApp(
        home: PrintersScreen(
          api: PrintersApi(
            ApiClient(baseUrl: 'http://backend', tokenStore: InMemoryTokenStore()..token = 't', httpClient: backend.client),
          ),
          usbPort: port,
          bridgeStore: store,
          onOpenBridge: () => bridgeOpened++,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> saveAs(WidgetTester tester, String name) async {
    await tester.enterText(find.byKey(const Key('printer-name')), name);
    await tester.tap(find.byKey(const Key('printer-save')));
    await tester.pumpAndSettle();
  }

  testWidgets('a device without USB shows the hint and offers no USB connection', (tester) async {
    await show(tester, FakeUsbPort(isSupported: false));

    expect(find.text('USB printers need Chrome or Edge on a computer, or the Android app.'), findsOneWidget);
    expect(find.byKey(const Key('usb-section')), findsNothing);

    await tester.tap(find.byKey(const Key('printer-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('printer-connection')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('printer-connection-usb')), findsNothing);
    expect(find.byKey(const Key('printer-connection-escpos')), findsWidgets);
  });

  testWidgets('"Add" on a listed USB printer pairs it with this device', (tester) async {
    await show(tester, FakeUsbPort(devices: [td80]));

    expect(find.text('USB printers on this device'), findsOneWidget);
    expect(find.text('Custom TD80'), findsOneWidget);
    expect(find.text('0DD4:0205 · TD1'), findsOneWidget);
    expect(find.byKey(const Key('open-bridge')), findsNothing);

    await tester.tap(find.byKey(const Key('usb-add-0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('printer-usb')), findsOneWidget);
    expect(find.byKey(const Key('printer-address')), findsNothing);
    await saveAs(tester, 'Counter');

    final saved = backend.printers.single;
    expect(saved['connection'], 'usb');
    expect(saved['usb'], {'vendorId': 0x0dd4, 'productId': 0x0205, 'serial': 'TD1'});
    final paired = (await store.list()).single;
    expect((paired.printerId, paired.name, paired.usb), (saved['id'], 'Counter', td80.identity));
    expect(paired.token, startsWith('token-${saved['id']}-'));

    expect(find.textContaining('Paired with this device'), findsOneWidget);
    expect(find.textContaining('Paired: Counter'), findsOneWidget);
    await tester.tap(find.byKey(const Key('open-bridge')));
    expect(bridgeOpened, 1);
  });

  testWidgets('the browser chooser adds a printer that was not allowed yet', (tester) async {
    final port = FakeUsbPort()..toRequest = td80;
    await show(tester, port);
    expect(find.text('No USB printer connected or allowed yet'), findsOneWidget);

    await tester.tap(find.byKey(const Key('usb-request')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('printer-usb')), findsOneWidget);
    await saveAs(tester, 'Counter');
    expect(backend.printers.single['usb'], {'vendorId': 0x0dd4, 'productId': 0x0205, 'serial': 'TD1'});
    expect(await store.list(), hasLength(1));
  });

  testWidgets('Android lists printers without a chooser', (tester) async {
    await show(tester, FakeUsbPort(devices: [td80], chooser: false));

    expect(find.byKey(const Key('usb-request')), findsNothing);
    expect(find.byKey(const Key('usb-add-0')), findsOneWidget);
  });

  testWidgets('"Pair again" pairs the printer with this device', (tester) async {
    final id = backend.addPrinter(
      'Counter',
      address: null,
      connection: 'usb',
      usb: {'vendorId': 0x0dd4, 'productId': 0x0205, 'serial': 'OLD'},
    );
    await show(tester, FakeUsbPort(devices: [td80], chooser: false));
    expect(find.textContaining('Paired with this device'), findsNothing);

    await tester.tap(find.byKey(const Key('printer-Counter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('printer-pair-again')));
    await tester.pumpAndSettle();

    expect(backend.pairings.single.printerId, id);
    expect(backend.pairings.single.usb, {'vendorId': 0x0dd4, 'productId': 0x0205, 'serial': 'TD1'});
    expect((await store.list()).single.token, backend.pairings.single.token);
    expect(find.text('Counter is paired with this device'), findsOneWidget);
    expect(find.byKey(const Key('printer-save')), findsNothing);
    expect(find.textContaining('Paired with this device'), findsOneWidget);
  });

  testWidgets('"Pair again" asks which printer when several are connected', (tester) async {
    backend.addPrinter('Counter', address: null, connection: 'usb', usb: {'vendorId': 1, 'productId': 2});
    await show(tester, FakeUsbPort(devices: [td80, other], chooser: false));

    await tester.tap(find.byKey(const Key('printer-Counter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('printer-pair-again')));
    await tester.pumpAndSettle();
    expect(find.text('Which USB printer?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('usb-choose-1')));
    await tester.pumpAndSettle();

    expect(backend.pairings.single.usb, {'vendorId': 0x04b8, 'productId': 0x0202, 'serial': null});
    expect((await store.list()).single.usb, other.identity);
  });

  testWidgets('"Pair again" is not offered for network printers or without USB', (tester) async {
    backend.addPrinter('Kitchen');
    backend.addPrinter('Counter', address: null, connection: 'usb', usb: {'vendorId': 1, 'productId': 2});
    await show(tester, FakeUsbPort(isSupported: false));

    for (final name in ['Kitchen', 'Counter']) {
      await tester.tap(find.byKey(Key('printer-$name')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('printer-pair-again')), findsNothing);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('deleting a USB printer removes its pairing', (tester) async {
    final id = backend.addPrinter('Counter', address: null, connection: 'usb', usb: {'vendorId': 1, 'productId': 2});
    await store.save(PairedPrinter(printerId: id, name: 'Counter', token: 'x', usb: (vendorId: 1, productId: 2, serial: null)));
    await show(tester, FakeUsbPort());

    await tester.tap(find.byKey(Key('printer-Counter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('printer-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('printer-delete-confirm')));
    await tester.pumpAndSettle();

    expect(backend.printers, isEmpty);
    expect(await store.list(), isEmpty);
  });
}
