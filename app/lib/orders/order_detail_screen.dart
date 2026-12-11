import 'package:flutter/material.dart';

import '../api/api_client.dart';
import '../invoices/invoice_api.dart';
import '../invoices/invoice_screen.dart';
import '../ui/phone_theme.dart';
import 'order_api.dart';
import 'order_history_screen.dart';
import 'order_models.dart';
import 'polling.dart';
import 'text_dialog.dart';

/// One sent order with its lines. Sent orders are final; admins can still
/// cancel single lines or void the whole order, which prints cancellation
/// tickets.
class OrderDetailScreen extends StatefulWidget {
  const OrderDetailScreen({
    super.key,
    required this.orderId,
    required this.orderApi,
    required this.isAdmin,
    this.invoiceApi,
  });

  final int orderId;
  final OrderApi orderApi;
  final bool isAdmin;

  /// Salon mode: issue and open the order's invoice.
  final InvoiceApi? invoiceApi;

  @override
  State<OrderDetailScreen> createState() => _OrderDetailScreenState();
}

class _OrderDetailScreenState extends State<OrderDetailScreen> with Polling {
  OrderData? _order;
  String? _error;
  bool _offline = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    poll();
  }

  @override
  Future<void> poll() async {
    if (_busy) return;
    try {
      final order = await widget.orderApi.load(widget.orderId);
      if (!mounted || _busy) return;
      setState(() {
        _order = order;
        _offline = false;
        _error = null;
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _offline = e.isConnectionError;
        if (!e.isConnectionError || _order == null) _error = e.message;
      });
    }
  }

  Future<String?> _askReason(String title, String action) => showDialog<String>(
    context: context,
    builder: (_) => TextDialog(title: title, label: 'Reason', action: action, required: true),
  );

  Future<void> _run(Future<OrderData> Function() op) async {
    setState(() => _busy = true);
    try {
      final order = await op();
      if (mounted) setState(() => _order = order);
    } on ApiError catch (e) {
      if (!mounted) return;
      if (e.isConnectionError) setState(() => _offline = true);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    // Shows changes made elsewhere, e.g. after a 409.
    await poll();
  }

  Future<void> _cancel(OrderLineData line) async {
    final reason = await _askReason('Cancel ${line.qty} × ${line.name}?', 'Cancel line');
    if (reason == null) return;
    await _run(() => widget.orderApi.cancelLine(widget.orderId, line.id, reason));
  }

  Future<void> _reprint(TicketData ticket) =>
      _run(() => widget.orderApi.reprint(widget.orderId, ticket.id));

  /// Issues the invoice of a confirmed salon order, e.g. one that was confirmed
  /// without invoicing (spec order-taking, "Order history in salon mode").
  Future<void> _issue(OrderData order) async {
    setState(() => _busy = true);
    try {
      final invoice = await widget.invoiceApi!.issue(order.id, newIdempotencyKey());
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Invoice ${invoice.number} issued')));
    } on ApiError catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    await poll();
  }

  Future<void> _openInvoice(InvoiceRef invoice) async {
    await openInvoice(context, widget.invoiceApi!, invoice.id, isAdmin: widget.isAdmin);
    await poll();
  }

  Future<void> _void(OrderData order) async {
    final reason = await _askReason(
      order.tableLabel != null
          ? 'Void the order for table ${order.tableLabel}?'
          : order.hasCustomer
          ? 'Void the order of ${order.customerName}?'
          : 'Void this order?',
      'Void order',
    );
    if (reason == null) return;
    await _run(() => widget.orderApi.voidOrder(order, reason));
  }

  @override
  Widget build(BuildContext context) {
    final order = _order;
    final text = Theme.of(context).textTheme;
    final canChange =
        widget.isAdmin && !_busy && !_offline && order != null && order.status == OrderStatus.sent;
    final canReprint = !_busy && !_offline;

    Widget body;
    if (_error != null && order == null) {
      body = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!),
            TextButton(onPressed: poll, child: const Text('Retry')),
          ],
        ),
      );
    } else if (order == null) {
      body = const Center(child: CircularProgressIndicator());
    } else {
      // On phones the header scrolls with the lines, so a warning with large
      // text cannot push the lines off the screen (spec phone-usability).
      final phone = isPhone(context);
      final header = <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(
            'Sent ${formatDate(order.sentAt.toLocal())} ${formatTime(order.sentAt)} by ${order.waiter}',
            key: const Key('order-sent-info'),
          ),
        ),
        for (final t in order.tickets.where((t) => t.needsAttention))
          Material(
            key: Key('print-warning-${t.id}'),
            color: Theme.of(context).colorScheme.errorContainer,
            child: ListTile(
              leading: Icon(
                t.status == TicketStatus.unclear ? Icons.help_outline : Icons.print_disabled,
              ),
              title: Text(
                t.status == TicketStatus.unclear
                    ? '${_ticketName(t)} unclear: ${t.error}'
                    : '${_ticketName(t)} failed: ${t.error}',
              ),
              subtitle: Text(
                t.status == TicketStatus.unclear
                    ? 'Check the tickets at the printer. Reprint only if it is missing.'
                    : 'Fix the printer, then reprint the ticket.',
              ),
              trailing: FilledButton.tonal(
                key: Key('print-warning-reprint-${t.id}'),
                onPressed: canReprint ? () => _reprint(t) : null,
                child: const Text('Reprint'),
              ),
            ),
          ),
        // Every sent order can be invoiced while invoices are on (change invoices-without-customer).
        if (order.status == OrderStatus.sent && widget.invoiceApi != null)
          ListTile(
            key: const Key('order-invoice'),
            leading: const Icon(Icons.receipt),
            title: Text(order.invoice == null ? 'Not invoiced' : 'Invoice ${order.invoice!.label}'),
            trailing: order.invoice == null || order.invoice!.status == 'cancelled'
                ? FilledButton(
                    key: const Key('order-issue-invoice'),
                    onPressed: _busy || _offline ? null : () => _issue(order),
                    child: const Text('Issue invoice'),
                  )
                : OutlinedButton(
                    key: const Key('order-open-invoice'),
                    onPressed: () => _openInvoice(order.invoice!),
                    child: const Text('Open invoice'),
                  ),
          ),
        if (order.status == OrderStatus.voided)
          Material(
            key: const Key('order-voided'),
            color: Theme.of(context).colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Text(
                '${withWhom('Voided', order.voidedBy, order.voidedAtStation)}: '
                '${order.voidReason}',
              ),
            ),
          ),
      ];
      final items = <Widget>[
        for (final line in order.lines)
          _LineTile(line: line, onCancel: canChange ? () => _cancel(line) : null),
        if (order.tickets.isNotEmpty) ...[
          const Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Text('Tickets', style: text.titleSmall),
          ),
          for (final t in order.tickets)
            _TicketTile(
              ticket: t,
              name: _ticketName(t),
              onReprint: canReprint && !t.inProgress ? () => _reprint(t) : null,
            ),
        ],
      ];
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!phone) ...header,
          Expanded(child: ListView(children: [if (phone) ...header, ...items])),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Row(
              children: [
                // The amount stays whole on narrow phones with large text.
                Expanded(child: Text('Total', style: text.titleMedium)),
                const SizedBox(width: 8),
                Text('CHF ${order.total}', key: const Key('order-total'), style: text.titleLarge),
              ],
            ),
          ),
        ],
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(order == null ? 'Order' : '${order.title} · #${order.id}'),
        actions: [
          if (widget.isAdmin && order != null && order.status == OrderStatus.sent)
            TextButton.icon(
              key: const Key('order-void'),
              onPressed: canChange ? () => _void(order) : null,
              icon: const Icon(Icons.block),
              label: const Text('Void order'),
            ),
        ],
      ),
      body: Column(
        children: [
          if (_offline) const NoConnectionBanner(),
          Expanded(child: body),
        ],
      ),
    );
  }
}

/// "Kitchen ticket", "Bar STORNO", "Kitchen reprint"; "Ticket", "STORNO",
/// "Reprint" for old tickets without a printer.
String _ticketName(TicketData t) {
  final where = t.printer;
  return switch (t.kind) {
    TicketKind.normal => where == null ? 'Ticket' : '$where ticket',
    TicketKind.storno => where == null ? 'STORNO' : '$where STORNO',
    TicketKind.reprint => where == null ? 'Reprint' : '$where reprint',
  };
}

class _TicketTile extends StatelessWidget {
  const _TicketTile({required this.ticket, required this.name, required this.onReprint});

  final TicketData ticket;
  final String name;

  /// Null while the ticket is waiting or being printed.
  final VoidCallback? onReprint;

  @override
  Widget build(BuildContext context) {
    final error = Theme.of(context).colorScheme.error;
    final reprinted = ticket.reprinted ? ' · reprinted' : '';
    final (icon, status, color) = switch (ticket.status) {
      TicketStatus.pending when ticket.waitingReason != null => (
        Icons.hourglass_top,
        'Waiting: ${ticket.waitingReason}',
        null,
      ),
      TicketStatus.pending || TicketStatus.printing => (Icons.hourglass_top, 'Printing…', null),
      TicketStatus.printed => (Icons.check_circle_outline, 'Printed', null),
      TicketStatus.unclear => (
        Icons.help_outline,
        'Unclear: ${ticket.error}$reprinted${ticket.resolution == 'printed' ? ' · found printed' : ''}',
        ticket.needsAttention ? error : null,
      ),
      TicketStatus.failed => (
        Icons.print_disabled,
        'Failed: ${ticket.error}$reprinted',
        ticket.reprinted ? null : error,
      ),
    };
    return ListTile(
      key: Key('ticket-${ticket.id}'),
      // Full-height rows on phones (spec phone-usability, "Reprint a ticket").
      dense: !isPhone(context),
      leading: Icon(icon, color: color),
      title: Text(ticket.label == null ? name : '$name · ${ticket.label}'),
      subtitle: Text(
        status,
        key: Key('ticket-status-${ticket.id}'),
        style: TextStyle(color: color),
      ),
      trailing: TextButton.icon(
        key: Key('ticket-reprint-${ticket.id}'),
        onPressed: onReprint,
        icon: const Icon(Icons.print),
        label: const Text('Reprint'),
      ),
    );
  }
}

class _LineTile extends StatelessWidget {
  const _LineTile({required this.line, required this.onCancel});

  final OrderLineData line;

  /// Null when the line cannot be cancelled (waiter, or already cancelled).
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final cancelled = line.status == LineStatus.cancelled;
    final subtitle = [
      if (line.note != null) line.note!,
      if (cancelled)
        '${withWhom('Cancelled', line.cancelledBy, line.cancelledAtStation)}: ${line.cancelReason}',
    ].join('\n');

    return ListTile(
      key: Key('line-${line.id}'),
      title: Text(
        '${line.qty} × ${line.name}',
        style: cancelled
            ? const TextStyle(decoration: TextDecoration.lineThrough, color: Colors.grey)
            : null,
      ),
      subtitle: subtitle.isEmpty ? null : Text(subtitle),
      isThreeLine: subtitle.contains('\n'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(line.lineTotal),
          if (!cancelled && onCancel != null)
            IconButton(
              key: Key('line-cancel-${line.id}'),
              tooltip: 'Cancel line',
              icon: const Icon(Icons.block),
              onPressed: onCancel,
            ),
        ],
      ),
    );
  }
}
