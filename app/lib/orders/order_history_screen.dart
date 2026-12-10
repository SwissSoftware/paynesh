import 'package:flutter/material.dart';

import '../api/api_client.dart';
import '../export/export_api.dart';
import '../export/export_dialog.dart';
import '../invoices/invoice_api.dart';
import 'order_api.dart';
import 'order_detail_screen.dart';
import 'order_models.dart';
import 'polling.dart';

/// The orders sent on one day, newest first. Refreshes while visible, so
/// orders sent on other devices appear within one poll.
class OrderHistoryScreen extends StatefulWidget {
  const OrderHistoryScreen({
    super.key,
    required this.orderApi,
    required this.isAdmin,
    this.exportApi,
    this.invoiceApi,
  });

  final OrderApi orderApi;

  /// Salon mode: issue and open invoices from the order detail.
  final InvoiceApi? invoiceApi;

  /// Set for admins: offers the CSV export.
  final ExportApi? exportApi;

  /// Admins can cancel lines and void orders in the detail view.
  final bool isAdmin;

  @override
  State<OrderHistoryScreen> createState() => _OrderHistoryScreenState();
}

class _OrderHistoryScreenState extends State<OrderHistoryScreen> with Polling {
  /// Null means today, as the server sees it.
  DateTime? _day;
  List<OrderSummary>? _orders;
  String? _error;
  bool _offline = false;
  final _tableFilter = TextEditingController();
  final _timeFilter = TextEditingController();
  final _amountFilter = TextEditingController();

  @override
  void initState() {
    super.initState();
    poll();
  }

  @override
  Future<void> poll() async {
    final day = _day;
    try {
      final orders = await widget.orderApi.history(day);
      if (!mounted || day != _day) return;
      setState(() {
        _orders = orders;
        _error = null;
        _offline = false;
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _offline = e.isConnectionError;
        if (!e.isConnectionError || _orders == null) _error = e.message;
      });
    }
  }

  DateTime get _shownDay {
    final now = DateTime.now();
    return _day ?? DateTime(now.year, now.month, now.day);
  }

  void _setDay(DateTime day) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    setState(() {
      _day = day == today ? null : day;
      _orders = null;
    });
    poll();
  }

  bool get _hasFilters =>
      _tableFilter.text.isNotEmpty || _timeFilter.text.isNotEmpty || _amountFilter.text.isNotEmpty;

  void _filterChanged(String _) => setState(() {});

  List<OrderSummary> _filterOrders(List<OrderSummary> orders) {
    final table = _tableFilter.text.trim().toLowerCase();
    final time = _timeFilter.text.trim();
    final amountText = _amountFilter.text.trim();
    final amount = _moneyInRappen(amountText);
    return orders.where((order) {
      if (table.isNotEmpty && !(order.tableLabel?.toLowerCase().contains(table) ?? false)) {
        return false;
      }
      if (time.isNotEmpty && !formatTime(order.sentAt).contains(time)) {
        return false;
      }
      if (amountText.isNotEmpty && (amount == null || _moneyInRappen(order.total) != amount)) {
        return false;
      }
      return true;
    }).toList();
  }

  void _clearFilters() {
    _tableFilter.clear();
    _timeFilter.clear();
    _amountFilter.clear();
    setState(() {});
  }

  @override
  void dispose() {
    _tableFilter.dispose();
    _timeFilter.dispose();
    _amountFilter.dispose();
    super.dispose();
  }

  Future<void> _pickDay() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _shownDay,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
    );
    if (picked != null) _setDay(picked);
  }

  Future<void> _export(ExportApi api) async {
    final file = await showDialog<String>(
      context: context,
      builder: (_) => ExportDialog(api: api, initialDay: _shownDay),
    );
    if (file != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Downloaded $file')));
    }
  }

  Future<void> _show(int orderId) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => OrderDetailScreen(
          orderId: orderId,
          orderApi: widget.orderApi,
          isAdmin: widget.isAdmin,
          invoiceApi: widget.invoiceApi,
        ),
      ),
    );
    await poll();
  }

  @override
  Widget build(BuildContext context) {
    final orders = _orders;
    final filteredOrders = orders == null ? null : _filterOrders(orders);
    final day = _shownDay;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_offline) const NoConnectionBanner(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              IconButton(
                key: const Key('history-prev-day'),
                tooltip: 'Previous day',
                icon: const Icon(Icons.chevron_left),
                onPressed: () => _setDay(day.subtract(const Duration(days: 1))),
              ),
              Expanded(
                child: TextButton.icon(
                  key: const Key('history-day'),
                  onPressed: _pickDay,
                  icon: const Icon(Icons.calendar_today),
                  label: Text(_day == null ? 'Today' : formatDate(day)),
                ),
              ),
              IconButton(
                key: const Key('history-next-day'),
                tooltip: 'Next day',
                icon: const Icon(Icons.chevron_right),
                onPressed: _day == null ? null : () => _setDay(day.add(const Duration(days: 1))),
              ),
              if (widget.exportApi case final api?)
                IconButton(
                  key: const Key('history-export'),
                  tooltip: 'Export as CSV',
                  icon: const Icon(Icons.file_download),
                  onPressed: () => _export(api),
                ),
            ],
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final fieldWidth = constraints.maxWidth <= 600
                  ? (constraints.maxWidth - 8) / 2
                  : 190.0;
              return Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: fieldWidth,
                    child: TextField(
                      key: const Key('history-filter-table'),
                      controller: _tableFilter,
                      onChanged: _filterChanged,
                      decoration: const InputDecoration(labelText: 'Table', isDense: true),
                    ),
                  ),
                  SizedBox(
                    width: fieldWidth,
                    child: TextField(
                      key: const Key('history-filter-time'),
                      controller: _timeFilter,
                      onChanged: _filterChanged,
                      decoration: const InputDecoration(labelText: 'Time', isDense: true),
                    ),
                  ),
                  SizedBox(
                    width: fieldWidth,
                    child: TextField(
                      key: const Key('history-filter-amount'),
                      controller: _amountFilter,
                      onChanged: _filterChanged,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Amount (CHF)', isDense: true),
                    ),
                  ),
                  if (_hasFilters)
                    IconButton(
                      key: const Key('history-clear-filters'),
                      tooltip: 'Clear filters',
                      onPressed: _clearFilters,
                      icon: const Icon(Icons.clear),
                    ),
                ],
              );
            },
          ),
        ),
        Expanded(
          child: _error != null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_error!),
                      TextButton(onPressed: poll, child: const Text('Retry')),
                    ],
                  ),
                )
              : orders == null
              ? const Center(child: CircularProgressIndicator())
              : orders.isEmpty
              ? const Center(child: Text('No orders sent on this day.'))
              : filteredOrders!.isEmpty
              ? const Center(child: Text('No orders match the filters.'))
              : ListView.separated(
                  itemCount: filteredOrders.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, i) => _OrderTile(
                    order: filteredOrders[i],
                    invoices: widget.invoiceApi != null,
                    onTap: () => _show(filteredOrders[i].id),
                  ),
                ),
        ),
      ],
    );
  }
}

int? _moneyInRappen(String value) {
  final match = RegExp(r'^(\d+)(?:[.,](\d{0,2}))?$').firstMatch(value.trim());
  if (match == null) return null;
  final rappen = (match.group(2) ?? '').padRight(2, '0');
  return int.parse(match.group(1)!) * 100 + int.parse(rappen);
}

class _OrderTile extends StatelessWidget {
  const _OrderTile({required this.order, required this.invoices, required this.onTap});

  final OrderSummary order;

  /// While invoices are on, every order shows its invoice status (spec order-taking).
  final bool invoices;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final error = Theme.of(context).colorScheme.error;
    final voided = order.status == OrderStatus.voided;
    final problem = switch (order.printStatus) {
      TicketStatus.failed => 'Ticket failed: ${order.printError}',
      TicketStatus.unclear => 'Ticket unclear: ${order.printError}',
      TicketStatus.pending when order.printError != null => 'Ticket waiting: ${order.printError}',
      _ => null,
    };
    final alarming =
        order.printStatus == TicketStatus.failed || order.printStatus == TicketStatus.unclear;
    final subtitle = [
      '${formatTime(order.sentAt)} · ${order.waiter}${voided ? ' · Voided' : ''}',
      if ((invoices || order.invoice != null) && !voided) order.invoice?.label ?? 'not invoiced',
      ?problem,
    ];
    return ListTile(
      key: Key('history-order-${order.id}'),
      onTap: onTap,
      leading: CircleAvatar(
        child: order.tableLabel != null
            ? Text(order.tableLabel!, style: text.labelLarge, maxLines: 1)
            : const Icon(Icons.person),
      ),
      title: Row(
        children: [
          Flexible(child: Text(order.title)),
          const SizedBox(width: 8),
          ?_printIcon(order.printStatus, error),
        ],
      ),
      subtitle: Text(
        subtitle.join('\n'),
        key: Key('history-subtitle-${order.id}'),
        style: alarming ? TextStyle(color: error) : null,
      ),
      isThreeLine: subtitle.length > 1,
      trailing: Text(
        'CHF ${order.total}',
        style: text.titleMedium?.copyWith(decoration: voided ? TextDecoration.lineThrough : null),
      ),
    );
  }

  Widget? _printIcon(TicketStatus? status, Color error) {
    final key = Key('print-status-${order.id}');
    return switch (status) {
      TicketStatus.failed => Tooltip(
        message: 'Ticket failed',
        child: Icon(Icons.print_disabled, key: key, color: error, size: 18),
      ),
      TicketStatus.unclear => Tooltip(
        message: 'Ticket unclear',
        child: Icon(Icons.help_outline, key: key, color: error, size: 18),
      ),
      TicketStatus.pending || TicketStatus.printing => Tooltip(
        message: order.printError == null ? 'Printing' : 'Waiting: ${order.printError}',
        child: Icon(Icons.hourglass_top, key: key, size: 18),
      ),
      TicketStatus.printed => Tooltip(
        message: 'Printed',
        child: Icon(Icons.print, key: key, size: 18, color: Colors.grey),
      ),
      null => null,
    };
  }
}

/// 29.10.2026
String formatDate(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';

/// 19:30, in the device's time zone.
String formatTime(DateTime t) {
  final local = t.toLocal();
  return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}
