import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../admin/tables_api.dart';
import '../api/api_client.dart';
import '../customers/customer_api.dart';
import '../customers/customer_models.dart';
import '../customers/customer_picker.dart';
import '../invoices/invoice_api.dart';
import '../menu/menu_api.dart';
import '../menu/menu_browser.dart';
import '../menu/menu_models.dart';
import 'draft_store.dart';
import 'order_api.dart';
import 'order_models.dart';
import 'polling.dart';
import 'table_group_prefs.dart';
import 'text_dialog.dart';

final _tableLabel = RegExp(r'^[A-Za-z0-9]{1,10}$');

/// Shown when sending failed for lack of a connection.
const sendMaybeFailedMessage =
    'Connection lost: the order may or may not have arrived. Sending again is safe and cannot '
    'create a second order.';

/// Taking an order: pick or type the table, tap menu tiles to build the order on
/// this device, adjust quantities and notes, and send it in one go. After a
/// successful send the screen is empty again; the order is in the history.
///
/// The order target follows the features (spec order-taking): a table while
/// [tables] is on; a customer while [customerApi] is set (customers on),
/// required when there are no tables and optional otherwise; neither for a
/// counter sale. With [invoiceApi] set (invoices on) and a customer, the main
/// button sends the order and issues its invoice in two steps, each with its
/// own idempotency key (spec invoicing, "Confirm and invoice in one step").
///
/// The orders being built live in [drafts], one per table, so they survive
/// switching sections and tables during the login (change
/// open-orders-per-table, design D1).
///
/// The chosen table is shown in one line; the table picker (group tabs,
/// favorite star, entry field, chips) opens in a bottom sheet from that line,
/// so the menu keeps the space (change add-table-groups, design D9). With
/// table groups, tabs filter the chips by group; the picker opens on the
/// waiter's favorite group from [groupPrefs] (design D5). A typed table is
/// still matched against all tables.
class OrderScreen extends StatefulWidget {
  const OrderScreen({
    super.key,
    required this.orderApi,
    required this.menuApi,
    required this.tablesApi,
    required this.drafts,
    this.tables = true,
    this.groupPrefs,
    this.customerApi,
    this.invoiceApi,
    this.sendTerm = 'Send',
  });

  final OrderApi orderApi;
  final MenuApi menuApi;
  final TablesApi tablesApi;

  /// The open orders of this login, per table.
  final DraftStore drafts;

  /// Whether orders belong to a table (feature `tables`).
  final bool tables;

  /// The logged-in user's favorite table group on this device.
  final TableGroupPrefs? groupPrefs;
  final CustomerApi? customerApi;
  final InvoiceApi? invoiceApi;

  /// The configured term for sending an order, e.g. "Send" or "Confirm".
  final String sendTerm;

  @override
  State<OrderScreen> createState() => _OrderScreenState();
}

class _OrderScreenState extends State<OrderScreen> with Polling {
  /// The picker's entry field only; the chosen table is in [_store].
  final _table = TextEditingController();

  DraftStore get _store => widget.drafts;
  OrderDraft get _draft => _store.current;
  List<DraftLine> get _lines => _draft.lines;

  /// Bumped on every state change, so an open table picker sheet shows the
  /// current tables, groups, and favorite (design D9).
  final _changes = ValueNotifier(0);
  bool _pickerOpen = false;

  /// The open picker sheet, closed when this screen goes away (for example
  /// when the session ends while the picker is open).
  Route<void>? _pickerRoute;

  /// Phone layout: the lines list can be shorter than the draft, so a newly
  /// added line is scrolled into view.
  final _linesScroll = ScrollController();
  List<MenuCategoryData>? _menu;
  List<TableData> _tables = const [];
  List<TableGroupData> _groups = const [];

  /// The selected group tab; null is "All". Screen state only: sending does
  /// not change it (design D5).
  int? _selectedGroupId;
  int? _favoriteGroupId;
  bool _favoriteLoaded = false;
  bool _tablesLoaded = false;
  String? _error;
  String? _tableError;

  /// Why the last send failed. Shown next to the send button rather than in a
  /// snack bar, which would cover the button needed to try again.
  String? _sendError;
  bool _offline = false;
  bool _sending = false;

  bool get _withCustomers => widget.customerApi != null;

  /// Without tables every order needs a customer while customers are on.
  bool get _customerRequired => _withCustomers && !widget.tables;

  /// Whether the main button also issues the invoice.
  /// Whether the main button also issues the invoice: with a customer (or where one is required). Without
  /// customer, invoicing is the secondary action (change invoices-without-customer, design D6).
  bool get _invoiceOnSend => widget.invoiceApi != null && (_customerRequired || _customer != null);

  bool get _invoicing => widget.invoiceApi != null;

  /// The customer of the order being built, while customers are on.
  CustomerData? get _customer => _draft.customer;
  String? _customerError;

  @override
  void initState() {
    super.initState();
    _table.text = _store.currentKey ?? '';
    _store.addListener(_draftsChanged);
    poll();
    _loadFavorite();
  }

  void _draftsChanged() {
    if (mounted) setState(() {});
  }

  /// A new screen (app start or login) opens on the stored favorite.
  Future<void> _loadFavorite() async {
    int? favorite;
    try {
      favorite = await widget.groupPrefs?.loadFavorite();
    } on Exception {
      favorite = null;
    }
    if (!mounted) return;
    setState(() {
      _favoriteGroupId = favorite;
      _selectedGroupId = favorite;
      _favoriteLoaded = true;
      _dropHiddenGroup();
    });
  }

  /// Groups with at least one active table, in admin order; only these get a tab.
  List<TableGroupData> get _shownGroups => [
    for (final g in _groups)
      if (_tables.any((t) => t.groupId == g.id)) g,
  ];

  /// Falls back to "All" when the selected group is no longer shown. The
  /// stored favorite stays, so it applies again if the group comes back.
  void _dropHiddenGroup() {
    if (!_favoriteLoaded || !_tablesLoaded) return;
    final selected = _selectedGroupId;
    if (selected != null && !_shownGroups.any((g) => g.id == selected)) _selectedGroupId = null;
  }

  /// The tab the picker opens on: the group of a chosen table outside the
  /// favorite ("All" for one without group), otherwise the favorite ("All"
  /// without one). Change favorite-table-group-default, design D1, D2.
  int? _openingGroup() {
    final chosen = _store.currentKey;
    for (final t in _tables) {
      if (t.number == chosen && t.groupId != _favoriteGroupId) return t.groupId;
    }
    return _favoriteGroupId;
  }

  void _selectGroup(int? groupId) => setState(() => _selectedGroupId = groupId);

  /// Saves [groupId] as favorite and selects it, without touching the draft.
  void _setFavorite(int groupId) {
    setState(() {
      _favoriteGroupId = groupId;
      _selectedGroupId = groupId;
    });
    widget.groupPrefs?.saveFavorite(groupId);
  }

  /// The open table picker shows the polled tables (design D9).
  @override
  bool get pollWhileCovered => _pickerOpen;

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _changes.value++;
  }

  @override
  void dispose() {
    final route = _pickerRoute;
    if (route != null && route.isActive) {
      // The tree is locked during dispose; close the sheet right after.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route.isActive) route.navigator?.removeRoute(route);
      });
    }
    _store.removeListener(_draftsChanged);
    _changes.dispose();
    _table.dispose();
    _linesScroll.dispose();
    super.dispose();
  }

  /// Keeps the menu and the tables current and notices when the server is
  /// unreachable.
  @override
  Future<void> poll() async {
    try {
      final menu = await widget.menuApi.load();
      // No table list while tables are off (spec business-features).
      final tables = widget.tables ? await widget.tablesApi.active() : const <TableData>[];
      final groups = widget.tables ? await widget.tablesApi.groups() : const <TableGroupData>[];
      if (mounted) {
        setState(() {
          _menu = menu;
          _tables = tables;
          _groups = groups;
          _tablesLoaded = true;
          _dropHiddenGroup();
          _offline = false;
          _error = null;
        });
      }
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _offline = e.isConnectionError;
        if (!e.isConnectionError || _menu == null) _error = e.message;
      });
    }
  }

  /// Applies a change to the draft. Any change means a new order for the
  /// server, so it needs a new idempotency key.
  void _edit(VoidCallback change) {
    // The confirmation of the previous order would cover the send button.
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    setState(() {
      change();
      _draft.sendKey = null;
      _sendError = null;
    });
    _store.changed();
  }

  void _addItem(MenuItemData item) {
    _edit(() {
      // Tapping a tile again raises the quantity of its line, unless that line
      // has a note (then it is a different request from the guest).
      final existing = _lines.where((l) => l.item.id == item.id && l.note == null && l.qty < 99);
      if (existing.isEmpty) {
        _lines.add(DraftLine(item));
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_linesScroll.hasClients) _linesScroll.jumpTo(_linesScroll.position.maxScrollExtent);
        });
      } else {
        existing.first.qty++;
      }
    });
  }

  /// Chooses the table [label] (design D2). Asks whether to take the lines
  /// along or leave them when the chosen table's order has lines; dismissing
  /// the question changes nothing. Lines without a table go along without a
  /// question.
  Future<void> _switchTo(String label) async {
    final target = DraftStore.keyOf(label);
    final from = _store.currentKey;
    if (target == null || target == from) {
      setState(() => _tableError = null);
      return;
    }
    var takeAlong = true;
    if (from != null && _lines.isNotEmpty) {
      final choice = await showDialog<bool>(
        context: context,
        builder: (context) => _SwitchTableDialog(from: from, to: target, count: _draft.itemCount),
      );
      if (choice == null || !mounted) return;
      takeAlong = choice;
    }
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    setState(() {
      _tableError = null;
      _sendError = null;
    });
    if (takeAlong) {
      _store.takeAlongTo(target);
    } else {
      _store.switchTo(target);
    }
    _table.text = _store.currentKey ?? '';
  }

  /// Opens the table picker sheet. Picking a chip or confirming a typed label
  /// closes it; all state stays in this screen (design D9).
  Future<void> _openPicker() async {
    if (_pickerOpen || !mounted) return;
    _pickerOpen = true;
    // Typing does not choose a table until confirmed; start from the chosen one.
    _table.text = _store.currentKey ?? '';
    // A tab selected earlier does not carry over to the next opening.
    setState(() {
      _selectedGroupId = _openingGroup();
      _dropHiddenGroup();
    });
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
      builder: (sheetContext) => ValueListenableBuilder(
        valueListenable: _changes,
        builder: (context, _, _) {
          // This screen is gone; the sheet is being closed (see dispose).
          if (!mounted) return const SizedBox.shrink();
          _pickerRoute = ModalRoute.of(sheetContext);
          void close() => Navigator.of(sheetContext).pop();
          final groups = _shownGroups;
          final selectedGroup = groups.any((g) => g.id == _selectedGroupId)
              ? _selectedGroupId
              : null;
          return SafeArea(
            top: false,
            left: false,
            right: false,
            child: _TableSheet(
              table: _table,
              openTables: _store.openTables,
              tableError: _tableError,
              enabled: !_sending,
              tables: selectedGroup == null
                  ? _tables
                  : [
                      for (final t in _tables)
                        if (t.groupId == selectedGroup) t,
                    ],
              groups: groups,
              selectedGroupId: selectedGroup,
              favoriteGroupId: _favoriteGroupId,
              onSelectGroup: _selectGroup,
              onFavoriteGroup: _setFavorite,
              onPick: (t) {
                close();
                _switchTo(t.number);
              },
              onSubmitted: () {
                final label = _table.text.trim();
                if (_tableLabel.hasMatch(label)) {
                  setState(() => _tableError = null);
                  close();
                  _switchTo(label);
                } else {
                  setState(() => _tableError = '1 to 10 letters or digits');
                }
              },
            ),
          );
        },
      ),
    );
    _pickerOpen = false;
    _pickerRoute = null;
  }

  Future<void> _editNote(DraftLine line) async {
    final note = await showDialog<String>(
      context: context,
      builder: (_) => TextDialog(
        title: 'Note for ${line.item.name}',
        label: 'Note',
        initial: line.note,
        action: 'Save',
      ),
    );
    if (note == null) return;
    _edit(() => line.note = note.isEmpty ? null : note);
  }

  Future<void> _pickCustomer() async {
    final picked = await showDialog<CustomerData>(
      context: context,
      builder: (_) => CustomerPickerDialog(api: widget.customerApi!),
    );
    if (picked == null) return;
    _edit(() {
      _draft.customer = picked;
      _customerError = null;
    });
  }

  /// Sends the order and, with [invoice], issues its invoice. If the order is
  /// sent but the invoice fails, the order stays sent and the reason is shown;
  /// the invoice can be issued later from the history.
  Future<void> _send({required bool invoice}) async {
    // The draft being sent; the UI is disabled while sending (design D3).
    final draft = _draft;
    final table = _store.currentKey ?? '';
    final customer = draft.customer;
    var valid = true;
    if (widget.tables && !_tableLabel.hasMatch(table)) {
      setState(() => _tableError = table.isEmpty ? 'Choose a table' : '1 to 10 letters or digits');
      valid = false;
      _openPicker();
    }
    if (_customerRequired && customer == null) {
      setState(() => _customerError = 'Choose a customer');
      valid = false;
    }
    if (!valid) return;
    setState(() {
      _tableError = null;
      _customerError = null;
      _sendError = null;
      _sending = true;
    });
    final key = draft.sendKey ??= newIdempotencyKey();
    try {
      final order = await widget.orderApi.send(
        List.of(draft.lines),
        key,
        tableLabel: widget.tables ? table : null,
        customerId: customer?.id,
      );
      if (!mounted) return;
      // Only the sent table's order is cleared; other open orders stay.
      _store.clearSent(draft);
      _table.clear();
      setState(() => _offline = false);
      final what = order.tableLabel != null
          ? 'Order for table ${order.tableLabel}'
          : customer != null
          ? 'Order for ${customer.name}'
          : 'Order';
      if (!invoice) {
        _message('$what ${_pastTense(widget.sendTerm)}');
        return;
      }
      try {
        final issued = await widget.invoiceApi!.issue(order.id, newIdempotencyKey());
        if (!mounted) return;
        final receipt = issued.receipt;
        _message(
          issued.receipts.isEmpty
              ? 'Invoice ${issued.number} issued, but no receipt was printed: no printer has '
                    'receipts switched on'
              : issued.noReceiptPrinted
              ? 'Invoice ${issued.number} issued, but no receipt was printed: ${receipt?.error}'
              : 'Invoice ${issued.number} issued',
        );
      } on ApiError catch (e) {
        if (!mounted) return;
        setState(() {
          _sendError =
              '$what ${_pastTense(widget.sendTerm)}, but the invoice was not issued: '
              '${e.message}. Issue it from the history.';
        });
      }
    } on ApiError catch (e) {
      if (!mounted) return;
      final inactive = (e.details['inactiveMenuItemIds'] as List?)?.cast<int>();
      if (inactive != null) {
        _edit(() => draft.lines.removeWhere((l) => inactive.contains(l.item.id)));
        await poll();
      }
      setState(() {
        if (e.isConnectionError) _offline = true;
        if (e.details['inactiveCustomerId'] != null) {
          draft.customer = null;
          _customerError = e.message;
        } else if (e.fieldErrors['customerId'] != null) {
          _customerError = e.fieldErrors['customerId'];
        } else if (e.fieldErrors['tableLabel'] != null) {
          _tableError = e.fieldErrors['tableLabel'];
        } else {
          // The answer may have been lost after the order arrived. The kept
          // idempotency key makes sending again safe (spec order-taking,
          // "Clear message when sending may have failed").
          _sendError = e.isConnectionError ? sendMaybeFailedMessage : e.message;
        }
      });
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// "Send" -> "sent", "Confirm" -> "confirmed"; other terms read "done".
  static String _pastTense(String term) => switch (term.toLowerCase()) {
    'send' => 'sent',
    'confirm' => 'confirmed',
    'sell' => 'sold',
    _ => 'done',
  };

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  @override
  Widget build(BuildContext context) {
    final menu = _menu;
    final wide = MediaQuery.sizeOf(context).width >= 720;

    Widget body;
    if (_error != null && menu == null) {
      body = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!),
            TextButton(
              onPressed: () {
                setState(() => _error = null);
                poll();
              },
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    } else if (menu == null) {
      body = const Center(child: CircularProgressIndicator());
    } else {
      final browser = MenuBrowser(
        categories: menu,
        imageUrl: widget.menuApi.imageUrl,
        onItemTap: _sending ? null : _addItem,
      );
      Widget panel({double? maxLinesHeight}) => _DraftPanel(
        compact: !wide,
        expanded: _store.expanded,
        onExpanded: (value) => _store.expanded = value,
        maxLinesHeight: maxLinesHeight,
        linesScroll: _linesScroll,
        tableLine: widget.tables
            ? _TableLine(
                number: _store.currentKey ?? '',
                tables: _tables,
                groups: _groups,
                error: _tableError,
                onTap: _sending ? null : _openPicker,
              )
            : null,
        customer: _withCustomers
            ? _CustomerField(
                customer: _customer,
                required: _customerRequired,
                error: _customerError,
                onTap: _sending ? null : _pickCustomer,
                onClear: _customerRequired || _sending
                    ? null
                    : () => _edit(() => _draft.customer = null),
              )
            : null,
        sendTerm: widget.sendTerm,
        invoiceOnSend: _invoiceOnSend,
        // The other choice next to the main button: send only, or send and invoice.
        onSecondary: _invoicing ? () => _send(invoice: !_invoiceOnSend) : null,
        sendError: _sendError,
        lines: _lines,
        offline: _offline,
        sending: _sending,
        onSend: () => _send(invoice: _invoiceOnSend),
        onQty: (line, qty) => _edit(() => line.qty = qty),
        onRemove: (line) => _edit(() => _lines.remove(line)),
        onNote: _editNote,
      );
      body = wide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: browser),
                const VerticalDivider(width: 1),
                SizedBox(width: 400, child: panel()),
              ],
            )
          // Phone: the menu gets the space the draft does not need. Collapsed,
          // the draft is one bar; expanded, the lines grow up to half the
          // height, then scroll (design D5).
          : LayoutBuilder(
              builder: (context, constraints) => Column(
                children: [
                  Expanded(child: browser),
                  const Divider(height: 1),
                  panel(maxLinesHeight: constraints.maxHeight * 0.5),
                ],
              ),
            );
    }

    return Column(
      children: [
        if (_offline) const NoConnectionBanner(),
        Expanded(child: body),
      ],
    );
  }
}

class _DraftPanel extends StatelessWidget {
  const _DraftPanel({
    required this.compact,
    this.expanded = true,
    this.onExpanded,
    this.maxLinesHeight,
    required this.linesScroll,
    this.tableLine,
    required this.sendError,
    required this.lines,
    required this.offline,
    required this.sending,
    required this.onSend,
    required this.onQty,
    required this.onRemove,
    required this.onNote,
    required this.sendTerm,
    required this.invoiceOnSend,
    this.customer,
    this.onSecondary,
  });

  /// While tables are on: the chosen table, opening the picker on tap.
  final Widget? tableLine;

  /// While customers are on: picks the order's customer.
  final Widget? customer;

  /// The configured term for sending, e.g. "Send" or "Confirm".
  final String sendTerm;

  /// The main button also issues the invoice.
  final bool invoiceOnSend;

  /// While invoices are on: the other choice, "send only" when the main button
  /// invoices, otherwise "send and invoice".
  final VoidCallback? onSecondary;

  /// Phone layout: the panel only takes the height it needs.
  final bool compact;

  /// Phone layout: whether the lines are shown; collapsed, the panel is one
  /// summary bar (design D5).
  final bool expanded;
  final void Function(bool expanded)? onExpanded;

  /// Phone layout: the lines list scrolls beyond this height.
  final double? maxLinesHeight;
  final ScrollController linesScroll;
  final String? sendError;
  final List<DraftLine> lines;
  final bool offline;
  final bool sending;
  final VoidCallback onSend;
  final void Function(DraftLine line, int qty) onQty;
  final void Function(DraftLine line) onRemove;
  final void Function(DraftLine line) onNote;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final total = lines.fold(0, (sum, l) => sum + l.totalRappen);
    final count = lines.fold(0, (sum, l) => sum + l.qty);
    final tiles = [
      for (final (i, line) in lines.indexed)
        _DraftLineTile(
          index: i,
          line: line,
          dense: compact,
          enabled: !sending,
          onQty: onQty,
          onRemove: onRemove,
          onNote: onNote,
        ),
    ];
    return Column(
      key: const Key('order-panel'),
      mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (customer != null)
          Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 4), child: customer),
        if (tableLine != null)
          Padding(padding: const EdgeInsets.fromLTRB(8, 4, 8, 0), child: tableLine),
        if (!compact)
          Expanded(
            child: lines.isEmpty
                ? const Center(child: Text('Tap items to add them.'))
                : ListView(children: tiles),
          )
        else if (expanded && lines.isNotEmpty)
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxLinesHeight ?? double.infinity),
            child: ListView(
              key: const Key('draft-lines'),
              controller: linesScroll,
              shrinkWrap: true,
              children: tiles,
            ),
          ),
        const Divider(height: 1),
        if (sendError != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Text(
              sendError!,
              key: const Key('send-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (!compact)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Row(
              children: [
                Text('Total', style: text.titleMedium),
                const Spacer(),
                Text('CHF ${chf(total)}', key: const Key('order-total'), style: text.titleLarge),
              ],
            ),
          )
        else
          // The summary bar: item count and total; a tap shows or hides the lines.
          InkWell(
            key: const Key('order-expand'),
            onTap: onExpanded == null ? null : () => onExpanded!(!expanded),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
              child: Row(
                children: [
                  Text(
                    count == 1 ? '1 item' : '$count items',
                    key: const Key('order-count'),
                    style: text.titleMedium,
                  ),
                  Text(' · ', style: text.titleMedium),
                  Text('CHF ${chf(total)}', key: const Key('order-total'), style: text.titleMedium),
                  const Spacer(),
                  Icon(
                    expanded ? Icons.expand_more : Icons.expand_less,
                    semanticLabel: expanded ? 'Hide lines' : 'Show lines',
                  ),
                ],
              ),
            ),
          ),
        Padding(
          padding: EdgeInsets.fromLTRB(16, 8, 16, compact ? 8 : 16),
          child: SizedBox(
            height: compact ? 48 : 52,
            child: FilledButton.icon(
              key: const Key('order-send'),
              onPressed: !offline && !sending && lines.isNotEmpty ? onSend : null,
              icon: sending
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.send),
              label: Text(
                sending
                    ? '$sendTerm…'
                    : lines.isEmpty
                    ? 'Nothing to ${sendTerm.toLowerCase()}'
                    : invoiceOnSend
                    ? '$sendTerm and invoice ($count)'
                    : '$sendTerm ($count)',
              ),
            ),
          ),
        ),
        if (onSecondary != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: TextButton(
              key: const Key('order-confirm-only'),
              onPressed: !offline && !sending && lines.isNotEmpty ? onSecondary : null,
              child: Text(
                invoiceOnSend ? '$sendTerm only, invoice later' : '$sendTerm and invoice',
              ),
            ),
          ),
      ],
    );
  }
}

/// The chosen table in one line: number, name, and group, or a prompt to
/// choose one. Tapping it opens the table picker sheet (design D6).
class _TableLine extends StatelessWidget {
  const _TableLine({
    required this.number,
    required this.tables,
    required this.groups,
    required this.error,
    required this.onTap,
  });

  /// The chosen table label, upper-cased; empty for none.
  final String number;

  /// All active tables, to show the name and group of a typed number too.
  final List<TableData> tables;
  final List<TableGroupData> groups;
  final String? error;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Builder(
      builder: (context) {
        TableData? match;
        for (final t in tables) {
          if (t.number == number) match = t;
        }
        String? group;
        for (final g in groups) {
          if (g.id == match?.groupId) group = g.name;
        }
        final label = number.isEmpty
            ? 'Choose table'
            : ['Table $number', ?match?.name, ?group].join(' · ');
        return ListTile(
          key: const Key('table-line'),
          dense: true,
          leading: Icon(
            Icons.table_restaurant_outlined,
            color: error != null ? theme.colorScheme.error : null,
          ),
          title: Text(
            label,
            key: const Key('table-line-label'),
            style: number.isEmpty
                ? theme.textTheme.titleMedium?.copyWith(color: theme.colorScheme.primary)
                : theme.textTheme.titleMedium,
          ),
          subtitle: error == null
              ? null
              : Text(
                  error!,
                  key: const Key('table-line-error'),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
          trailing: Text(
            number.isEmpty ? '' : 'Change',
            style: TextStyle(color: theme.colorScheme.primary),
          ),
          onTap: onTap,
        );
      },
    );
  }
}

/// The table picker in the bottom sheet: group tabs with the favorite star,
/// the narrow entry field, and the chips of the selected group (design D6, D9).
class _TableSheet extends StatelessWidget {
  const _TableSheet({
    required this.table,
    required this.openTables,
    required this.tableError,
    required this.enabled,
    required this.tables,
    required this.groups,
    required this.selectedGroupId,
    required this.favoriteGroupId,
    required this.onSelectGroup,
    required this.onFavoriteGroup,
    required this.onPick,
    required this.onSubmitted,
  });

  final TextEditingController table;

  /// Tables with an open order on this device, and their item counts.
  final Map<String, int> openTables;
  final String? tableError;
  final bool enabled;

  /// The tables of the selected group, or all active tables.
  final List<TableData> tables;

  /// The groups that get a tab; empty means no tabs.
  final List<TableGroupData> groups;
  final int? selectedGroupId;
  final int? favoriteGroupId;
  final void Function(int? groupId) onSelectGroup;
  final void Function(int groupId) onFavoriteGroup;
  final void Function(TableData table) onPick;
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context) {
    return Padding(
      key: const Key('table-sheet'),
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (groups.isNotEmpty) ...[
            _GroupTabs(
              groups: groups,
              selectedId: selectedGroupId,
              favoriteId: favoriteGroupId,
              onSelect: onSelectGroup,
              onFavorite: onFavoriteGroup,
            ),
            const SizedBox(height: 12),
          ],
          // Narrow, sized for 10 characters (design D6).
          SizedBox(
            width: 110,
            child: TextField(
              key: const Key('table-input'),
              controller: table,
              enabled: enabled,
              onSubmitted: (_) => onSubmitted(),
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(
                labelText: 'Table',
                errorText: tableError,
                errorMaxLines: 3,
                border: const OutlineInputBorder(),
              ),
              textCapitalization: TextCapitalization.characters,
              inputFormatters: [LengthLimitingTextInputFormatter(10)],
            ),
          ),
          if (tables.isNotEmpty) ...[
            const SizedBox(height: 12),
            Flexible(
              child: SingleChildScrollView(
                child: _TableChips(
                  tables: tables,
                  selected: table,
                  openTables: openTables,
                  onPick: enabled ? onPick : null,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The configured tables as chips. Typing a table's number selects its chip
/// as well. Tables with an open order show a badge with its item count
/// (design D4).
class _TableChips extends StatelessWidget {
  const _TableChips({
    required this.tables,
    required this.selected,
    required this.openTables,
    required this.onPick,
  });

  final List<TableData> tables;
  final TextEditingController selected;
  final Map<String, int> openTables;
  final void Function(TableData table)? onPick;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return ValueListenableBuilder(
      valueListenable: selected,
      builder: (context, value, _) {
        final current = value.text.trim().toUpperCase();
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final t in tables)
              ChoiceChip(
                key: Key('table-chip-${t.number}'),
                selected: t.number == current,
                showCheckmark: false,
                onSelected: onPick == null ? null : (_) => onPick!(t),
                label: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(t.number, style: text.titleMedium),
                        if (openTables[t.number] case final count?) ...[
                          const SizedBox(width: 6),
                          Badge(key: Key('table-chip-open-${t.number}'), label: Text('$count')),
                        ],
                      ],
                    ),
                    if (t.name != null) Text(t.name!, style: text.labelSmall),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Asks whether the lines of table [from] go along to table [to] (true) or
/// stay at [from] (false); dismissing returns null (design D2).
class _SwitchTableDialog extends StatelessWidget {
  const _SwitchTableDialog({required this.from, required this.to, required this.count});

  final String from;
  final String to;
  final int count;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('table-switch'),
      title: Text('Table $from has ${count == 1 ? '1 item' : '$count items'}'),
      content: Text('Take them along to table $to, or leave them at table $from?'),
      actions: [
        TextButton(
          key: const Key('table-switch-leave'),
          onPressed: () => Navigator.pop(context, false),
          child: Text('Leave at table $from'),
        ),
        FilledButton(
          key: const Key('table-switch-take'),
          onPressed: () => Navigator.pop(context, true),
          child: Text('Take along to table $to'),
        ),
      ],
    );
  }
}

/// "All" plus a tab per group, and the star that marks the selected group as
/// the waiter's favorite. A long press on a tab makes it the favorite as well.
class _GroupTabs extends StatelessWidget {
  const _GroupTabs({
    required this.groups,
    required this.selectedId,
    required this.favoriteId,
    required this.onSelect,
    required this.onFavorite,
  });

  final List<TableGroupData> groups;

  /// Null is "All".
  final int? selectedId;
  final int? favoriteId;
  final void Function(int? groupId) onSelect;
  final void Function(int groupId) onFavorite;

  @override
  Widget build(BuildContext context) {
    final selected = selectedId;
    final isFavorite = selected != null && selected == favoriteId;
    return Row(
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              spacing: 8,
              children: [
                ChoiceChip(
                  key: const Key('table-group-all'),
                  label: const Text('All'),
                  selected: selected == null,
                  showCheckmark: false,
                  onSelected: (_) => onSelect(null),
                ),
                for (final g in groups)
                  GestureDetector(
                    onLongPress: () => onFavorite(g.id),
                    child: ChoiceChip(
                      key: Key('table-group-${g.id}'),
                      label: Text(g.name),
                      avatar: g.id == favoriteId ? const Icon(Icons.star, size: 18) : null,
                      selected: selected == g.id,
                      showCheckmark: false,
                      onSelected: (_) => onSelect(g.id),
                    ),
                  ),
              ],
            ),
          ),
        ),
        IconButton(
          key: const Key('table-group-favorite'),
          tooltip: isFavorite ? 'Favorite group' : 'Make this group my favorite',
          icon: Icon(isFavorite ? Icons.star : Icons.star_border),
          onPressed: selected == null || isFavorite ? null : () => onFavorite(selected),
        ),
      ],
    );
  }
}

class _DraftLineTile extends StatelessWidget {
  const _DraftLineTile({
    required this.index,
    required this.line,
    this.dense = false,
    required this.enabled,
    required this.onQty,
    required this.onRemove,
    required this.onNote,
  });

  /// Position in the draft; draft lines have no server id yet.
  final int index;
  final DraftLine line;

  /// Phone layout: tighter spacing, so long names keep some room next to the
  /// buttons.
  final bool dense;
  final bool enabled;
  final void Function(DraftLine line, int qty) onQty;
  final void Function(DraftLine line) onRemove;
  final void Function(DraftLine line) onNote;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      key: Key('draft-line-$index'),
      visualDensity: dense ? VisualDensity.compact : null,
      contentPadding: dense ? const EdgeInsets.only(left: 16, right: 4) : null,
      horizontalTitleGap: dense ? 8 : null,
      title: Text(line.item.name, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: line.note == null ? null : Text(line.note!),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: Key('line-dec-$index'),
            tooltip: 'One less',
            icon: const Icon(Icons.remove_circle_outline),
            onPressed: enabled && line.qty > 1 ? () => onQty(line, line.qty - 1) : null,
          ),
          Text('${line.qty}', key: Key('line-qty-$index')),
          IconButton(
            key: Key('line-inc-$index'),
            tooltip: 'One more',
            icon: const Icon(Icons.add_circle_outline),
            onPressed: enabled && line.qty < 99 ? () => onQty(line, line.qty + 1) : null,
          ),
          IconButton(
            key: Key('line-note-$index'),
            tooltip: 'Note',
            icon: const Icon(Icons.edit_note),
            onPressed: enabled ? () => onNote(line) : null,
          ),
          IconButton(
            key: Key('line-remove-$index'),
            tooltip: 'Remove',
            icon: const Icon(Icons.delete_outline),
            onPressed: enabled ? () => onRemove(line) : null,
          ),
        ],
      ),
    );
  }
}

/// The customer of the order, tap to pick another. Optional customers can be
/// removed again.
class _CustomerField extends StatelessWidget {
  const _CustomerField({
    required this.customer,
    required this.required,
    required this.error,
    required this.onTap,
    this.onClear,
  });

  final CustomerData? customer;
  final bool required;
  final String? error;
  final VoidCallback? onTap;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      key: const Key('order-customer'),
      onTap: onTap,
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: required ? 'Customer' : 'Customer (optional)',
          errorText: error,
          prefixIcon: const Icon(Icons.person),
          suffixIcon: customer != null && onClear != null
              ? IconButton(
                  key: const Key('order-customer-clear'),
                  tooltip: 'No customer',
                  icon: const Icon(Icons.clear),
                  onPressed: onClear,
                )
              : const Icon(Icons.search),
          border: const OutlineInputBorder(),
        ),
        child: Text(
          customer == null ? 'Choose a customer' : '${customer!.name} (No. ${customer!.number})',
        ),
      ),
    );
  }
}
