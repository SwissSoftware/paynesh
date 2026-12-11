import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paynesh_pos/admin/printers_api.dart';
import 'package:paynesh_pos/admin/printers_screen.dart';
import 'package:paynesh_pos/api/api_client.dart';
import 'package:paynesh_pos/auth/token_store.dart';
import 'package:paynesh_pos/orders/order_history_screen.dart' show formatTime;

import 'support/app_harness.dart';
import 'support/fake_backend.dart';
import 'support/phone.dart';

/// Logs in on the History tab (or as an admin), with Cola and Margherita on
/// the menu.
Future<(AppHarness, int, int)> start(
  WidgetTester tester, {
  bool admin = false,
}) async {
  final app = AppHarness(tester);
  final b = app.backend;
  b.addStaff('anna', 'waiter', '4711', displayName: 'Anna');
  b.addStaff('boss', 'admin', '1111', displayName: 'Boss');
  final cola = b.addItem(b.addCategory('Drinks'), 'Cola', '4.50');
  final pizza = b.addItem(b.addCategory('Pizzas'), 'Margherita', '18.00');
  await app.start();
  await app.login(admin ? 'boss' : 'anna', admin ? '1111' : '4711');
  return (app, cola, pizza);
}

Future<void> open(WidgetTester tester, String section) async {
  await tester.tap(find.text(section));
  await tester.pumpAndSettle();
}

void main() {
  group('print status', () {
    testWidgets('a failed ticket is flagged in the history with its error', (
      tester,
    ) async {
      final (app, cola, pizza) = await start(tester);
      final anna = app.backend.staff.first;
      final failed = app.backend.addSentOrder('12', anna, [(pizza, 1)]);
      app.backend.addTicket(failed, status: 'failed', error: 'printer offline');
      final ok = app.backend.addSentOrder('3', anna, [(cola, 1)]);
      app.backend.addTicket(ok, printer: 'Bar');

      await open(tester, 'History');

      expect(
        find.textContaining('Ticket failed: printer offline'),
        findsOneWidget,
      );
      final failedIcon = tester.widget<Icon>(
        find.byKey(Key('print-status-${failed['id']}')),
      );
      expect(failedIcon.icon, Icons.print_disabled);
      final okIcon = tester.widget<Icon>(
        find.byKey(Key('print-status-${ok['id']}')),
      );
      expect(okIcon.icon, Icons.print);
    });

    testWidgets('a waiter reprints a failed ticket and the warning goes away', (
      tester,
    ) async {
      final (app, _, pizza) = await start(tester);
      final order = app.backend.addSentOrder('12', app.backend.staff.first, [
        (pizza, 1),
      ]);
      final ticket = app.backend.addTicket(
        order,
        status: 'failed',
        error: 'paper end',
      );
      await open(tester, 'History');
      await tester.tap(find.byKey(Key('history-order-${order['id']}')));
      await tester.pumpAndSettle();

      expect(find.text('Kitchen ticket failed: paper end'), findsOneWidget);
      await tester.tap(
        find.byKey(Key('print-warning-reprint-${ticket['id']}')),
      );
      await tester.pumpAndSettle();

      final tickets = order['tickets'] as List;
      expect(tickets, hasLength(2));
      expect((tickets.last as Map)['kind'], 'reprint');
      expect(find.byKey(Key('print-warning-${ticket['id']}')), findsNothing);
      expect(find.text('Failed: paper end · reprinted'), findsOneWidget);
      expect(find.text('Kitchen reprint'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.textContaining('Ticket failed'), findsNothing);
    });

    testWidgets('on a phone a ticket row and its reprint button are full targets', (
      tester,
    ) async {
      // Spec phone-usability, "Reprint a ticket".
      final (app, _, pizza) = await start(tester);
      final order = app.backend.addSentOrder('12', app.backend.staff.first, [(pizza, 1)]);
      final ticket = app.backend.addTicket(order, status: 'failed', error: 'paper end');
      await pumpPhone(tester, 400);
      await open(tester, 'History');
      await tester.tap(find.byKey(Key('history-order-${order['id']}')));
      await tester.pumpAndSettle();

      final row = find.byKey(Key('ticket-${ticket['id']}'));
      final reprint = find.byKey(Key('ticket-reprint-${ticket['id']}'));
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      expect(tester.getSize(row).height, greaterThanOrEqualTo(48));
      expect(tester.getSize(reprint).height, greaterThanOrEqualTo(48));
      expectMinFontSize(tester, 14);
      expect(tester.takeException(), isNull);

      await tester.tap(reprint);
      await tester.pumpAndSettle();
      expect((order['tickets'] as List), hasLength(2));
    });

    testWidgets('a ticket still printing cannot be reprinted yet', (
      tester,
    ) async {
      final (app, cola, _) = await start(tester);
      final order = app.backend.addSentOrder('12', app.backend.staff.first, [
        (cola, 1),
      ]);
      final ticket = app.backend.addTicket(
        order,
        printer: 'Bar',
        status: 'pending',
      );
      await open(tester, 'History');
      await tester.tap(find.byKey(Key('history-order-${order['id']}')));
      await tester.pumpAndSettle();

      expect(find.text('Printing…'), findsOneWidget);
      final button = tester.widget<TextButton>(
        find.byKey(Key('ticket-reprint-${ticket['id']}')),
      );
      expect(button.onPressed, isNull);
    });

    testWidgets('an old ticket without a printer still shows its error', (
      tester,
    ) async {
      final (app, _, pizza) = await start(tester);
      final order = app.backend.addSentOrder('12', app.backend.staff.first, [
        (pizza, 1),
      ]);
      app.backend.addTicket(
        order,
        printer: null,
        status: 'failed',
        error: 'no printer configured',
      );
      await open(tester, 'History');
      await tester.tap(find.byKey(Key('history-order-${order['id']}')));
      await tester.pumpAndSettle();

      expect(find.text('Ticket failed: no printer configured'), findsOneWidget);
    });
  });

  group('print status details', () {
    testWidgets(
      'the history tells waiting, unclear, and failed tickets apart with the reason',
      (tester) async {
        final (app, cola, pizza) = await start(tester);
        final anna = app.backend.staff.first;
        final waiting = app.backend.addSentOrder('1', anna, [(cola, 1)]);
        app.backend.addTicket(
          waiting,
          printer: 'Bar',
          status: 'pending',
          waitingReason: 'paper end',
        );
        final unclear = app.backend.addSentOrder('2', anna, [(pizza, 1)]);
        app.backend.addTicket(
          unclear,
          status: 'unclear',
          error: 'no answer from printer',
        );
        final failed = app.backend.addSentOrder('3', anna, [(pizza, 1)]);
        app.backend.addTicket(
          failed,
          status: 'failed',
          error: 'device ID not found on the printer',
        );

        await open(tester, 'History');

        expect(
          find.textContaining('Ticket waiting: paper end'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Ticket unclear: no answer from printer'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Ticket failed: device ID not found'),
          findsOneWidget,
        );
        Icon icon(Map<String, dynamic> o) =>
            tester.widget<Icon>(find.byKey(Key('print-status-${o['id']}')));
        expect(icon(waiting).icon, Icons.hourglass_top);
        expect(icon(unclear).icon, Icons.help_outline);
        expect(icon(failed).icon, Icons.print_disabled);
      },
    );

    testWidgets(
      'an unclear ticket asks to check the pile and shows its number',
      (tester) async {
        final (app, _, pizza) = await start(tester);
        final order = app.backend.addSentOrder('12', app.backend.staff.first, [
          (pizza, 1),
        ]);
        final ticket = app.backend.addTicket(
          order,
          status: 'unclear',
          error: 'no answer from printer',
          label: 'KITCHEN 0042',
        );
        await open(tester, 'History');
        await tester.tap(find.byKey(Key('history-order-${order['id']}')));
        await tester.pumpAndSettle();

        expect(
          find.text('Kitchen ticket unclear: no answer from printer'),
          findsOneWidget,
        );
        expect(
          find.text(
            'Check the tickets at the printer. Reprint only if it is missing.',
          ),
          findsOneWidget,
        );
        expect(find.text('Kitchen ticket · KITCHEN 0042'), findsOneWidget);

        await tester.tap(
          find.byKey(Key('print-warning-reprint-${ticket['id']}')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(Key('print-warning-${ticket['id']}')), findsNothing);
      },
    );

    testWidgets('a waiting ticket shows why it waits and cannot be reprinted', (
      tester,
    ) async {
      final (app, cola, _) = await start(tester);
      final order = app.backend.addSentOrder('12', app.backend.staff.first, [
        (cola, 1),
      ]);
      final ticket = app.backend.addTicket(
        order,
        printer: 'Bar',
        status: 'pending',
        waitingReason: 'cover open',
      );
      await open(tester, 'History');
      await tester.tap(find.byKey(Key('history-order-${order['id']}')));
      await tester.pumpAndSettle();

      expect(find.text('Waiting: cover open'), findsOneWidget);
      final button = tester.widget<TextButton>(
        find.byKey(Key('ticket-reprint-${ticket['id']}')),
      );
      expect(button.onPressed, isNull);
    });

    testWidgets(
      'a line cancelled at a station says who cancelled it and where',
      (tester) async {
        final (app, cola, pizza) = await start(tester);
        final order = app.backend.addSentOrder('12', app.backend.staff.first, [
          (cola, 1),
          (pizza, 1),
        ]);
        final lines = (order['lines'] as List).cast<Map<String, dynamic>>();
        lines[0]
          ..['status'] = 'cancelled'
          ..['cancelReason'] = 'sold out'
          ..['cancelledBy'] = 'Anna'
          ..['cancelledAtStation'] = 'Station Bar';
        lines[1]
          ..['status'] = 'cancelled'
          ..['cancelReason'] = 'wrong table'
          ..['cancelledBy'] = 'Boss';
        await open(tester, 'History');
        await tester.tap(find.byKey(Key('history-order-${order['id']}')));
        await tester.pumpAndSettle();

        expect(
          find.text('Cancelled by Anna at Station Bar: sold out'),
          findsOneWidget,
        );
        expect(find.text('Cancelled by Boss: wrong table'), findsOneWidget);
      },
    );
  });

  group('printer setup', () {
    int category(AppHarness app, String name) =>
        app.backend.categories.firstWhere((c) => c['name'] == name)['id']
            as int;

    testWidgets(
      'an admin adds the bar printer for a category and runs a test print',
      (tester) async {
        final (app, _, _) = await start(tester, admin: true);
        app.backend.addPrinter(
          'Kitchen',
          categoryIds: [category(app, 'Pizzas')],
        );
        await open(tester, 'Printers');
        expect(find.text('Not printed: Drinks'), findsOneWidget);

        await tester.tap(find.byKey(const Key('printer-add')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('printer-name')), 'Bar');
        await tester.enterText(
          find.byKey(const Key('printer-address')),
          '192.168.1.51',
        );
        await tester.tap(find.byKey(const Key('printer-category-Drinks')));
        await tester.tap(find.byKey(const Key('printer-save')));
        await tester.pumpAndSettle();

        expect(app.backend.printers.last, containsPair('printsTickets', true));
        expect(app.backend.printers.last['categoryIds'], [
          category(app, 'Drinks'),
        ]);
        expect(find.byKey(const Key('printer-Bar')), findsOneWidget);
        expect(find.byKey(const Key('printer-unprinted')), findsNothing);
        expect(
          tester.widget<Text>(find.byKey(const Key('printer-info-Bar'))).data,
          contains('Tickets: Drinks'),
        );

        await tester.tap(find.byKey(const Key('printer-test-Bar')));
        await tester.pumpAndSettle();
        expect(app.backend.testPrints, ['Bar']);
        expect(find.text('Test print sent to Bar'), findsOneWidget);
      },
    );

    testWidgets('a category can go to two printers', (tester) async {
      final (app, _, _) = await start(tester, admin: true);
      app.backend.addPrinter('Kitchen', categoryIds: [category(app, 'Pizzas')]);
      await open(tester, 'Printers');

      await tester.tap(find.byKey(const Key('printer-add')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('printer-name')), 'Pass');
      await tester.enterText(
        find.byKey(const Key('printer-address')),
        '192.168.1.52',
      );
      await tester.tap(find.byKey(const Key('printer-category-Pizzas')));
      await tester.tap(find.byKey(const Key('printer-category-Drinks')));
      await tester.tap(find.byKey(const Key('printer-save')));
      await tester.pumpAndSettle();

      expect(app.backend.printers, hasLength(2));
      expect(app.backend.printers.last['categoryIds'], [
        category(app, 'Pizzas'),
        category(app, 'Drinks'),
      ]);
      expect(
        tester.widget<Text>(find.byKey(const Key('printer-info-Pass'))).data,
        contains('Tickets: Drinks, Pizzas'),
      );
    });

    testWidgets('a salon adds a receipt printer', (tester) async {
      final (app, _, _) = await start(tester, admin: true);
      app.backend.salon.useSalon();
      // The app picks up the changed features when it comes back to the foreground.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      await open(tester, 'Printers');

      await tester.tap(find.byKey(const Key('printer-add')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('printer-name')), 'Counter');
      await tester.enterText(
        find.byKey(const Key('printer-address')),
        '192.168.1.60',
      );
      await tester.tap(find.byKey(const Key('printer-tickets')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('printer-categories')), findsNothing);
      await tester.tap(find.byKey(const Key('printer-receipts')));
      await tester.tap(find.byKey(const Key('printer-save')));
      await tester.pumpAndSettle();

      expect(app.backend.printers.single, containsPair('printsReceipts', true));
      expect(app.backend.printers.single, containsPair('printsTickets', false));
      expect(
        tester.widget<Text>(find.byKey(const Key('printer-info-Counter'))).data,
        contains('Receipts'),
      );
    });

    testWidgets(
      'a hosted installation shows that printing needs a device in the restaurant',
      (tester) async {
        final (app, _, _) = await start(tester, admin: true);
        app.backend.directPrinting = false;
        app.backend.addPrinter('Kitchen');
        await open(tester, 'Printers');

        expect(
          find.text('Printing needs a device in the restaurant'),
          findsOneWidget,
        );
        expect(find.byKey(const Key('printer-search')), findsNothing);
        expect(find.byKey(const Key('printer-test-Kitchen')), findsNothing);
        expect(find.byKey(const Key('printer-Kitchen')), findsOneWidget);
      },
    );

    testWidgets(
      'a hosted installation shows and test-prints a USB printer paired elsewhere',
      (tester) async {
        final (app, _, _) = await start(tester, admin: true);
        app.backend
          ..directPrinting = false
          ..addPrinter(
            'Counter',
            connection: PrinterConnection.usb,
            address: null,
            usb: {'vendorId': 14076, 'productId': 32770},
            status: 'offline',
            statusDetail: 'print bridge not connected',
          );
        await open(tester, 'Printers');

        expect(find.byKey(const Key('printer-search')), findsNothing);
        expect(find.byKey(const Key('printer-Counter')), findsOneWidget);
        expect(
          tester
              .widget<Text>(find.byKey(const Key('printer-info-Counter')))
              .data,
          contains('Paired with another device'),
        );
        expect(
          tester
              .widget<Text>(find.byKey(const Key('printer-status-Counter')))
              .data,
          'Status: offline: print bridge not connected',
        );
        expect(find.byKey(const Key('printer-test-Counter')), findsOneWidget);

        await tester.tap(find.byKey(const Key('printer-test-Counter')));
        await tester.pumpAndSettle();

        expect(app.backend.testPrints, ['Counter']);
        expect(app.backend.pairings, isEmpty);
        expect(app.backend.discoverRequests, isEmpty);
      },
    );

    testWidgets(
      'an on-site installation offers printer search and test print',
      (tester) async {
        final (app, _, _) = await start(tester, admin: true);
        app.backend.addPrinter('Kitchen');
        await open(tester, 'Printers');

        expect(find.byKey(const Key('printer-needs-device')), findsNothing);
        expect(find.byKey(const Key('printer-search')), findsOneWidget);
        expect(find.byKey(const Key('printer-test-Kitchen')), findsOneWidget);
      },
    );

    testWidgets('a failed test print shows the printer error', (tester) async {
      final (app, _, _) = await start(tester, admin: true);
      app.backend.addPrinter('Kitchen');
      app.backend.testPrintErrors['Kitchen'] = 'cover open';
      await open(tester, 'Printers');

      await tester.tap(find.byKey(const Key('printer-test-Kitchen')));
      await tester.pumpAndSettle();

      expect(
        find.text('Test print on Kitchen failed: cover open'),
        findsOneWidget,
      );
    });

    testWidgets(
      'the printer list shows the status and when each station was last seen',
      (tester) async {
        final (app, _, _) = await start(tester, admin: true);
        app.backend.addPrinter('Bar');
        app.backend.printers.first
          ..['status'] = 'paper end'
          ..['stations'] = [
            {
              'id': 1,
              'name': 'Station Bar',
              'lastSeenAt': '2026-10-29T18:30:02Z',
            },
            {'id': 2, 'name': 'Spare tablet', 'lastSeenAt': null},
          ];
        await open(tester, 'Printers');

        final info = tester
            .widget<Text>(find.byKey(const Key('printer-info-Bar')))
            .data!;
        expect(
          tester.widget<Text>(find.byKey(const Key('printer-status-Bar'))).data,
          'Status: paper end',
        );
        expect(
          info,
          contains(
            'Station Bar: last seen ${formatTime(DateTime.parse('2026-10-29T18:30:02Z'))}',
          ),
        );
        expect(info, contains('Spare tablet: never connected'));
      },
    );

    testWidgets(
      'a ready printer shows its status in green, an offline one in the error color',
      (tester) async {
        final (app, _, _) = await start(tester, admin: true);
        app.backend.addPrinter('Bar');
        app.backend.addPrinter('Kitchen', address: '192.168.1.51');
        app.backend.printers[0]['status'] = 'ready';
        app.backend.printers[1]['status'] = 'offline';
        await open(tester, 'Printers');

        final ready = tester.widget<Text>(
          find.byKey(const Key('printer-status-Bar')),
        );
        final offline = tester.widget<Text>(
          find.byKey(const Key('printer-status-Kitchen')),
        );
        final context = tester.element(
          find.byKey(const Key('printer-status-Bar')),
        );
        expect(ready.data, 'Status: ready');
        expect(ready.style?.color, Colors.green.shade700);
        expect(offline.data, 'Status: offline');
        expect(offline.style?.color, Theme.of(context).colorScheme.error);
      },
    );

    group('connections (change add-escpos-printers)', () {
      Future<void> choose(WidgetTester tester, Key field, String option) async {
        await tester.tap(find.byKey(field));
        await tester.pumpAndSettle();
        await tester.tap(find.text(option).last);
        await tester.pumpAndSettle();
      }

      testWidgets('an admin adds an ESC/POS network printer on 58 mm paper', (
        tester,
      ) async {
        final (app, _, _) = await start(tester, admin: true);
        await open(tester, 'Printers');
        await tester.tap(find.byKey(const Key('printer-add')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('printer-device-id')), findsOneWidget);
        expect(find.byKey(const Key('printer-port')), findsNothing);
        await tester.tap(find.byKey(const Key('printer-connection')));
        await tester.pumpAndSettle();
        expect(find.text('USB on a device'), findsNothing);
        await tester.tap(find.text('ESC/POS in the network').last);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('printer-device-id')), findsNothing);
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('printer-port')))
              .controller!
              .text,
          '9100',
        );
        await tester.enterText(find.byKey(const Key('printer-name')), 'Bar');
        await tester.enterText(
          find.byKey(const Key('printer-address')),
          '192.168.1.120',
        );
        await choose(
          tester,
          const Key('printer-paper-width'),
          '58 mm (32 characters)',
        );
        await tester.tap(find.byKey(const Key('printer-save')));
        await tester.pumpAndSettle();

        final bar = app.backend.printers.single;
        expect(
          (bar['connection'], bar['port'], bar['paperWidth']),
          ('escpos', 9100, 58),
        );
        expect(
          tester.widget<Text>(find.byKey(const Key('printer-info-Bar'))).data,
          contains('192.168.1.120:9100 · ESC/POS · 58 mm'),
        );
      });

      testWidgets(
        'a USB printer shows its device and bridge status and keeps its connection when edited',
        (tester) async {
          final (app, _, _) = await start(tester, admin: true);
          app.backend.addPrinter(
            'Counter',
            connection: 'usb',
            address: null,
            usb: {'vendorId': 0x36FC, 'productId': 0x8002, 'serial': null},
            status: 'offline',
            statusDetail: 'print bridge not connected',
          );
          await open(tester, 'Printers');

          expect(
            tester
                .widget<Text>(find.byKey(const Key('printer-info-Counter')))
                .data,
            contains('USB on a device · 36FC:8002'),
          );
          expect(
            find.text('Status: offline: print bridge not connected'),
            findsOneWidget,
          );

          await tester.tap(find.byKey(const Key('printer-Counter')));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('printer-address')), findsNothing);
          expect(find.byKey(const Key('printer-usb')), findsOneWidget);
          await tester.tap(find.byKey(const Key('printer-save')));
          await tester.pumpAndSettle();

          final counter = app.backend.printers.single;
          expect(counter['connection'], 'usb');
          expect(counter['usb'], {
            'vendorId': 0x36FC,
            'productId': 0x8002,
            'serial': null,
          });
        },
      );

      testWidgets('a connection of a newer app is kept when editing', (
        tester,
      ) async {
        final (app, _, _) = await start(tester, admin: true);
        app.backend.addPrinter('Bar', connection: 'serial', port: 3);
        await open(tester, 'Printers');

        await tester.tap(find.byKey(const Key('printer-Bar')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('printer-connection-unknown')),
          findsOneWidget,
        );
        await tester.enterText(find.byKey(const Key('printer-name')), 'Bar 2');
        await tester.tap(find.byKey(const Key('printer-save')));
        await tester.pumpAndSettle();

        final bar = app.backend.printers.single;
        expect(
          (bar['name'], bar['connection'], bar['port']),
          ('Bar 2', 'serial', 3),
        );
      });
    });

    group('address warnings', () {
      Future<void> enterAddress(WidgetTester tester, String address) async {
        await tester.enterText(
          find.byKey(const Key('printer-address')),
          address,
        );
        await tester.pumpAndSettle();
      }

      testWidgets('a public address warns and can still be saved', (
        tester,
      ) async {
        final (app, _, _) = await start(tester, admin: true);
        await open(tester, 'Printers');
        await tester.tap(find.byKey(const Key('printer-add')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('printer-name')),
          'Kitchen',
        );

        await enterAddress(tester, '192.1.168.106');
        expect(find.byKey(const Key('printer-address-public')), findsOneWidget);
        expect(
          find.byKey(const Key('printer-address-duplicate')),
          findsNothing,
        );
        await tester.tap(find.byKey(const Key('printer-save')));
        await tester.pumpAndSettle();

        expect(app.backend.printers.single['address'], '192.1.168.106');
      });

      testWidgets('on a phone the warning is readable', (tester) async {
        // Spec phone-usability, "Hint and error text readable".
        await start(tester, admin: true);
        await pumpPhone(tester, 400);
        await tester.tap(find.byKey(const Key('nav-more')));
        await tester.pumpAndSettle();
        await open(tester, 'Printers');
        await tester.tap(find.byKey(const Key('printer-add')));
        await tester.pumpAndSettle();

        await enterAddress(tester, '192.1.168.106');

        expect(
          fontSizeOf(tester, find.byKey(const Key('printer-address-public'))),
          greaterThanOrEqualTo(14),
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets('an address used by another printer names it', (
        tester,
      ) async {
        final (app, _, _) = await start(tester, admin: true);
        app.backend.addPrinter(
          'Kitchen old',
          address: 'http://192.168.1.106:80/',
          active: false,
        );
        await open(tester, 'Printers');
        await tester.tap(find.byKey(const Key('printer-add')));
        await tester.pumpAndSettle();

        await enterAddress(tester, '192.168.1.106');

        expect(find.byKey(const Key('printer-address-public')), findsNothing);
        expect(
          tester
              .widget<Text>(find.byKey(const Key('printer-address-duplicate')))
              .data,
          contains('"Kitchen old" (inactive) already uses this address'),
        );
        await enterAddress(tester, '192.168.1.107');
        expect(
          find.byKey(const Key('printer-address-duplicate')),
          findsNothing,
        );
      });

      testWidgets('a host name gets no network warning', (tester) async {
        await start(tester, admin: true);
        await open(tester, 'Printers');
        await tester.tap(find.byKey(const Key('printer-add')));
        await tester.pumpAndSettle();

        await enterAddress(tester, 'kitchen-printer.local');
        expect(find.byKey(const Key('printer-address-public')), findsNothing);
        await enterAddress(tester, '10.0.0.5:8008');
        expect(find.byKey(const Key('printer-address-public')), findsNothing);
        await enterAddress(tester, '8.8.8.8');
        expect(find.byKey(const Key('printer-address-public')), findsOneWidget);
      });
    });

    group('search', () {
      void seedFound(FakeBackend b) {
        b.addPrinter('Bar', address: '192.168.1.50');
        b.foundPrinters['192.168.1'] = [
          {'address': '192.168.1.50', 'state': 'READY', 'hint': null},
          {'address': '192.168.1.77', 'state': 'EPOS_OFF', 'hint': null},
          {'address': '192.168.1.115', 'state': 'READY', 'hint': null},
          {
            'address': '192.168.1.116',
            'state': 'READY',
            'hint': 'The device ID is not local_printer',
          },
        ];
      }

      Future<void> openSearch(WidgetTester tester) async {
        await tester.tap(find.byKey(const Key('printer-search')));
        await tester.pumpAndSettle();
      }

      testWidgets(
        'search status and results stay usable with a phone keyboard',
        (tester) async {
          final (app, _, _) = await start(tester, admin: true);
          app.backend
            ..discoveryGate = Completer<void>()
            ..foundPrinters['192.168.1'] = [
              {'address': '192.168.1.50', 'state': 'READY'},
              {'address': '192.168.1.51', 'state': 'READY'},
              {'address': '192.168.1.52', 'state': 'READY'},
              {'address': '192.168.1.53', 'state': 'READY'},
            ];
          app.usbPort.chooser = false;
          await open(tester, 'Printers');

          await tester.tap(find.byKey(const Key('printer-search')));
          await tester.pump();
          tester.view.physicalSize = const Size(400, 720);
          tester.view.viewInsets = const FakeViewPadding(bottom: 300);
          tester.platformDispatcher.textScaleFactorTestValue = 1.3;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await tester.pump();

          expect(find.text('Searching… nothing is printed'), findsOneWidget);
          expect(tester.takeException(), isNull);
          app.backend.discoveryGate!.complete();
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('printer-search-summary')),
            findsOneWidget,
          );
          final lastAdd = find.byKey(
            const Key('printer-found-add-192.168.1.53'),
          );
          await tester.ensureVisible(lastAdd);
          expect(tester.getRect(lastAdd).bottom, lessThanOrEqualTo(420));
          await tester.tap(find.text('Close'));
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('printer-search-summary')), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        'lists ready, ePOS-Print off, and already added printers of this network',
        (tester) async {
          final (app, _, _) = await start(tester, admin: true);
          seedFound(app.backend);
          await open(tester, 'Printers');

          await openSearch(tester);

          expect(app.backend.discoverRequests, [null]);
          expect(
            tester
                .widget<Text>(find.byKey(const Key('printer-search-summary')))
                .data,
            'Searched 192.168.1.x in 2.8 s',
          );
          expect(
            find.byKey(const Key('printer-found-add-192.168.1.115')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('printer-found-setup-192.168.1.77')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('printer-found-add-192.168.1.77')),
            findsNothing,
          );
          expect(find.text('Added as Bar'), findsOneWidget);
          expect(
            find.byKey(const Key('printer-found-add-192.168.1.50')),
            findsNothing,
          );
          expect(
            find.textContaining('The device ID is not local_printer'),
            findsOneWidget,
          );
          double y(String a) =>
              tester.getTopLeft(find.byKey(Key('printer-found-$a'))).dy;
          expect(y('192.168.1.50'), lessThan(y('192.168.1.77')));
          expect(y('192.168.1.77'), lessThan(y('192.168.1.115')));
        },
      );

      testWidgets(
        'a failed network search does not hide a USB printer paired elsewhere',
        (tester) async {
          final (app, _, _) = await start(tester, admin: true);
          app.backend
            ..addPrinter(
              'Counter',
              connection: PrinterConnection.usb,
              address: null,
              usb: {'vendorId': 14076, 'productId': 32770},
              status: 'offline',
              statusDetail: 'print bridge not connected',
            )
            ..foundPrinters['192.168.1'] = [
              {
                'address': '192.168.1.51',
                'state': 'NO_ANSWER',
                'reason': 'no answer in time',
              },
            ];
          await open(tester, 'Printers');

          await openSearch(tester);

          expect(find.textContaining('no answer in time'), findsOneWidget);
          await tester.tap(find.text('Close'));
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('printer-Counter')), findsOneWidget);
          expect(
            tester
                .widget<Text>(find.byKey(const Key('printer-info-Counter')))
                .data,
            contains('Paired with another device'),
          );
          expect(
            find.byKey(const Key('printer-status-Counter')),
            findsOneWidget,
          );
        },
      );

      testWidgets('adding a found printer fills in its address', (
        tester,
      ) async {
        final (app, _, _) = await start(tester, admin: true);
        seedFound(app.backend);
        await open(tester, 'Printers');
        await openSearch(tester);

        await tester.tap(
          find.byKey(const Key('printer-found-add-192.168.1.115')),
        );
        await tester.pumpAndSettle();

        final address = tester.widget<TextField>(
          find.byKey(const Key('printer-address')),
        );
        expect(address.controller!.text, '192.168.1.115');
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('printer-device-id')))
              .controller!
              .text,
          'local_printer',
        );
        await tester.enterText(
          find.byKey(const Key('printer-name')),
          'Kitchen',
        );
        await tester.tap(find.byKey(const Key('printer-save')));
        await tester.pumpAndSettle();

        expect(app.backend.printers.last['name'], 'Kitchen');
        expect(app.backend.printers.last['address'], '192.168.1.115');
        expect(find.byKey(const Key('printer-Kitchen')), findsOneWidget);
      });

      testWidgets(
        'adding a found ESC/POS printer fills in connection, address, and port 9100',
        (tester) async {
          final (app, _, _) = await start(tester, admin: true);
          app.backend.foundPrinters['192.168.1'] = [
            {'address': '192.168.1.120', 'state': 'ESCPOS_READY'},
          ];
          await open(tester, 'Printers');
          await openSearch(tester);

          expect(find.text('ESC/POS ready (port 9100)'), findsOneWidget);
          await tester.tap(
            find.byKey(const Key('printer-found-add-192.168.1.120')),
          );
          await tester.pumpAndSettle();

          expect(find.text('ESC/POS in the network'), findsOneWidget);
          expect(
            tester
                .widget<TextField>(find.byKey(const Key('printer-address')))
                .controller!
                .text,
            '192.168.1.120',
          );
          expect(
            tester
                .widget<TextField>(find.byKey(const Key('printer-port')))
                .controller!
                .text,
            '9100',
          );
          await tester.enterText(find.byKey(const Key('printer-name')), 'Bar');
          await tester.tap(find.byKey(const Key('printer-save')));
          await tester.pumpAndSettle();

          final bar = app.backend.printers.last;
          expect(
            (bar['connection'], bar['address'], bar['port']),
            ('escpos', '192.168.1.120', 9100),
          );
        },
      );

      testWidgets('an empty result says so', (tester) async {
        final (_, _, _) = await start(tester, admin: true);
        await open(tester, 'Printers');

        await openSearch(tester);

        expect(find.text('No printers found in 192.168.1.x.'), findsOneWidget);
      });

      testWidgets(
        'an unknown device network asks for the network, and an entered one is sent',
        (tester) async {
          final (app, _, _) = await start(tester, admin: true);
          app.backend.discoveryDeviceNetwork = null;
          app.backend.foundPrinters['10.0.5'] = [
            {'address': '10.0.5.20', 'state': 'READY', 'hint': null},
          ];
          await open(tester, 'Printers');

          await openSearch(tester);
          expect(
            find.text('Enter the network to search, e.g. 192.168.1'),
            findsOneWidget,
          );

          await tester.enterText(
            find.byKey(const Key('printer-search-network')),
            '8.8.8',
          );
          await tester.tap(find.byKey(const Key('printer-search-start')));
          await tester.pumpAndSettle();
          expect(
            find.textContaining('Enter a private network'),
            findsOneWidget,
          );

          await tester.enterText(
            find.byKey(const Key('printer-search-network')),
            '10.0.5',
          );
          await tester.tap(find.byKey(const Key('printer-search-start')));
          await tester.pumpAndSettle();

          expect(app.backend.discoverRequests, [null, '8.8.8', '10.0.5']);
          expect(
            find.byKey(const Key('printer-found-add-10.0.5.20')),
            findsOneWidget,
          );
        },
      );

      testWidgets(
        'a configured printer that does not answer is shown with the reason',
        (tester) async {
          final (app, _, _) = await start(tester, admin: true);
          app.backend.addPrinter('Bar', address: '192.168.1.50');
          app.backend.discoveryRetried = 1;
          app.backend.foundPrinters['192.168.1'] = [
            {
              'address': '192.168.1.50',
              'state': 'NO_ANSWER',
              'reason': 'no connection',
            },
            {'address': '192.168.1.100', 'state': 'READY'},
          ];
          await open(tester, 'Printers');

          await openSearch(tester);

          expect(
            tester
                .widget<Text>(find.byKey(const Key('printer-search-summary')))
                .data,
            'Searched 192.168.1.x in 2.8 s (1 answered slowly)',
          );
          final status = tester.widget<Text>(
            find.byKey(const Key('printer-found-status-192.168.1.50')),
          );
          expect(status.data, 'Bar · Not answering: no connection');
          expect(
            status.style?.color,
            Theme.of(tester.element(find.byType(AlertDialog)))
                .colorScheme
                .error,
          );
          expect(
            find.byKey(const Key('printer-found-add-192.168.1.50')),
            findsNothing,
          );
          expect(
            find.byKey(const Key('printer-found-add-192.168.1.100')),
            findsOneWidget,
          );
        },
      );

      testWidgets('one address is checked and explained', (tester) async {
        final (app, _, _) = await start(tester, admin: true);
        app.backend.foundPrinters['192.168.1.1'] = [
          {
            'address': '192.168.1.1',
            'state': 'NOT_EPSON',
            'reason': 'not an Epson printer',
          },
        ];
        await open(tester, 'Printers');
        await openSearch(tester);

        await tester.enterText(
          find.byKey(const Key('printer-search-network')),
          '192.168.1.199',
        );
        await tester.tap(find.byKey(const Key('printer-search-start')));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<Text>(find.byKey(const Key('printer-search-summary')))
              .data,
          'Checked 192.168.1.199 in 2.8 s',
        );
        expect(find.text('Not answering: no connection'), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('printer-search-network')),
          '192.168.1.1',
        );
        await tester.tap(find.byKey(const Key('printer-search-start')));
        await tester.pumpAndSettle();
        expect(find.text('not an Epson printer'), findsOneWidget);
        expect(
          find.byKey(const Key('printer-found-add-192.168.1.1')),
          findsNothing,
        );
        expect(app.backend.discoverRequests, [
          null,
          '192.168.1.199',
          '192.168.1.1',
        ]);
      });

      testWidgets('with several server networks the admin taps one', (
        tester,
      ) async {
        final (app, _, _) = await start(tester, admin: true);
        app.backend.discoveryDeviceNetwork = null;
        app.backend.discoveryServerNetworks = ['192.168.1', '10.0.5'];
        app.backend.foundPrinters['10.0.5'] = [
          {'address': '10.0.5.20', 'state': 'READY'},
        ];
        await open(tester, 'Printers');

        await openSearch(tester);
        expect(
          find.text('Enter the network to search, e.g. 192.168.1 or 10.0.5'),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('printer-search-choice-10.0.5')));
        await tester.pumpAndSettle();

        expect(app.backend.discoverRequests, [null, '10.0.5']);
        expect(
          find.byKey(const Key('printer-found-add-10.0.5.20')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('printer-search-choice-10.0.5')),
          findsNothing,
        );
      });

      testWidgets('Open setup opens the printer\'s web configuration', (
        tester,
      ) async {
        final backend = FakeBackend()..addStaff('boss', 'admin', '1111');
        backend.sessions['t'] = backend.staff.first;
        seedFound(backend);
        final opened = <Uri>[];
        await tester.pumpWidget(
          MaterialApp(
            home: PrintersScreen(
              api: PrintersApi(
                ApiClient(
                  baseUrl: 'http://backend',
                  tokenStore: InMemoryTokenStore()..token = 't',
                  httpClient: backend.client,
                ),
              ),
              openUrl: (url) async {
                opened.add(url);
                return true;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        await openSearch(tester);

        await tester.tap(
          find.byKey(const Key('printer-found-setup-192.168.1.77')),
        );
        await tester.pumpAndSettle();

        expect(opened, [Uri.parse('http://192.168.1.77/')]);
      });
    });

    group('delete', () {
      Future<void> openPrinter(WidgetTester tester, String name) async {
        await tester.tap(find.byKey(Key('printer-$name')));
        await tester.pumpAndSettle();
      }

      testWidgets('deletes a printer after confirming, cancelling keeps it', (
        tester,
      ) async {
        final (app, _, _) = await start(tester, admin: true);
        app.backend.addPrinter('Test', address: '192.168.1.99');
        await open(tester, 'Printers');
        await openPrinter(tester, 'Test');

        await tester.tap(find.byKey(const Key('printer-delete')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cancel').last);
        await tester.pumpAndSettle();
        expect(app.backend.printers, hasLength(1));

        await tester.tap(find.byKey(const Key('printer-delete')));
        await tester.pumpAndSettle();
        expect(find.text('Delete Test?'), findsOneWidget);
        await tester.tap(find.byKey(const Key('printer-delete-confirm')));
        await tester.pumpAndSettle();

        expect(app.backend.printers, isEmpty);
        expect(find.byKey(const Key('printer-Test')), findsNothing);
      });

      Future<void> deleteConfirmed(WidgetTester tester) async {
        await tester.tap(find.byKey(const Key('printer-delete')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('printer-delete-confirm')));
        await tester.pumpAndSettle();
      }

      FilledButton redirectButton(WidgetTester tester) =>
          tester.widget<FilledButton>(
            find.byKey(const Key('printer-open-tickets-redirect')),
          );

      TextButton discardButton(WidgetTester tester) =>
          tester.widget<TextButton>(
            find.byKey(const Key('printer-open-tickets-discard')),
          );

      testWidgets(
        'open tickets are redirected to the suggested or a chosen printer',
        (tester) async {
          final (app, _, _) = await start(tester, admin: true);
          final b = app.backend;
          b.addPrinter('Kitchen old', address: '192.168.1.106');
          final kitchen = b.addPrinter('Kitchen', address: '192.168.1.106');
          final pass = b.addPrinter('Pass', address: '192.168.1.60');
          b.openTickets['Kitchen old'] = (pending: 3, unclear: 1);
          await open(tester, 'Printers');
          await openPrinter(tester, 'Kitchen old');

          await deleteConfirmed(tester);

          expect(find.byKey(const Key('printer-open-tickets')), findsOneWidget);
          expect(
            tester
                .widget<Text>(
                  find.byKey(const Key('printer-open-tickets-count')),
                )
                .data,
            contains('4 open tickets (1 unclear)'),
          );
          expect(
            tester
                .widget<DropdownButtonFormField<int>>(
                  find.byKey(const Key('printer-open-tickets-target')),
                )
                .initialValue,
            kitchen,
          );
          expect(b.printers, hasLength(3));

          await tester.tap(
            find.byKey(const Key('printer-open-tickets-target')),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Pass · 192.168.1.60').last);
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const Key('printer-open-tickets-redirect')),
          );
          await tester.pumpAndSettle();

          expect(b.openTicketChoices, [
            {
              'printer': 'Kitchen old',
              'via': 'delete',
              'action': 'redirect',
              'target': pass,
            },
          ]);
          expect(b.printers.map((p) => p['name']), ['Kitchen', 'Pass']);
          expect(find.byKey(const Key('printer-save')), findsNothing);
        },
      );

      testWidgets('deactivating with open tickets asks and discards them', (
        tester,
      ) async {
        final (app, _, _) = await start(tester, admin: true);
        final b = app.backend;
        b.addPrinter('Bar', address: '192.168.1.50');
        b.addPrinter('Bar 2', address: '192.168.1.51');
        b.openTickets['Bar'] = (pending: 2, unclear: 0);
        await open(tester, 'Printers');
        await openPrinter(tester, 'Bar');

        await tester.tap(find.byKey(const Key('printer-active')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('printer-save')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('printer-open-tickets')), findsOneWidget);
        expect(b.printers.first['active'], isTrue);
        expect(
          redirectButton(tester).onPressed,
          isNull,
          reason: 'no target suggested yet',
        );
        await tester.tap(find.byKey(const Key('printer-open-tickets-discard')));
        await tester.pumpAndSettle();

        expect(b.openTicketChoices, [
          {'printer': 'Bar', 'via': 'deactivate', 'action': 'discard'},
        ]);
        expect(b.printers.first['active'], isFalse);
        expect(find.byKey(const Key('printer-save')), findsNothing);
      });

      testWidgets(
        'cancelling the question keeps the printer and the form open',
        (tester) async {
          final (app, _, _) = await start(tester, admin: true);
          app.backend.addPrinter('Bar', address: '192.168.1.50');
          app.backend.openTickets['Bar'] = (pending: 1, unclear: 0);
          await open(tester, 'Printers');
          await openPrinter(tester, 'Bar');

          await deleteConfirmed(tester);
          await tester.tap(find.text('Cancel').last);
          await tester.pumpAndSettle();

          expect(app.backend.printers, hasLength(1));
          expect(app.backend.openTicketChoices, isEmpty);
          expect(find.byKey(const Key('printer-save')), findsOneWidget);
        },
      );

      testWidgets('unclear tickets cannot be discarded when deleting', (
        tester,
      ) async {
        final (app, _, _) = await start(tester, admin: true);
        app.backend.addPrinter('Bar', address: '192.168.1.50');
        app.backend.addPrinter('Bar 2', address: '192.168.1.51');
        app.backend.openTickets['Bar'] = (pending: 1, unclear: 1);
        await open(tester, 'Printers');
        await openPrinter(tester, 'Bar');

        await deleteConfirmed(tester);

        expect(discardButton(tester).onPressed, isNull);
        expect(
          find.byKey(const Key('printer-open-tickets-hint')),
          findsOneWidget,
        );
      });

      testWidgets('without another active printer only discard is offered', (
        tester,
      ) async {
        final (app, _, _) = await start(tester, admin: true);
        app.backend.addPrinter('Bar', address: '192.168.1.50');
        app.backend.addPrinter(
          'Bar old',
          address: '192.168.1.51',
          active: false,
        );
        app.backend.openTickets['Bar'] = (pending: 1, unclear: 0);
        await open(tester, 'Printers');
        await openPrinter(tester, 'Bar');

        await deleteConfirmed(tester);

        expect(
          find.byKey(const Key('printer-open-tickets-redirect')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('printer-open-tickets-target')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('printer-delete-deactivate')),
          findsNothing,
        );
        await tester.tap(find.byKey(const Key('printer-open-tickets-discard')));
        await tester.pumpAndSettle();

        expect(app.backend.printers.map((p) => p['name']), ['Bar old']);
      });

      testWidgets('a new printer has no delete button', (tester) async {
        await start(tester, admin: true);
        await open(tester, 'Printers');

        await tester.tap(find.byKey(const Key('printer-add')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('printer-delete')), findsNothing);
      });
    });

    testWidgets('waiters do not see the printer setup', (tester) async {
      await start(tester);
      expect(find.text('Printers'), findsNothing);
    });
  });
}
