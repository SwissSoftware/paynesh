import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/api_client.dart';
import 'tables_api.dart';

/// Admin: the restaurant's tables, which waiters pick when taking an order,
/// and the groups (rows or areas) that sort them into tabs on the order screen.
/// Sent orders keep their table number as text, so editing or deleting a
/// table or group never changes them.
class TablesScreen extends StatefulWidget {
  const TablesScreen({super.key, required this.api});

  final TablesApi api;

  @override
  State<TablesScreen> createState() => _TablesScreenState();
}

class _TablesScreenState extends State<TablesScreen> {
  List<TableData>? _tables;
  List<TableGroupData> _groups = const [];
  String? _error;

  /// The ids of the tables selected for deleting, or null outside of
  /// selection mode (design D8).
  Set<int>? _selected;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final tables = await widget.api.list();
      final groups = await widget.api.adminGroups();
      if (mounted) {
        setState(() {
          _tables = tables;
          _groups = groups;
          _error = null;
          // Tables deleted meanwhile cannot stay selected.
          _selected?.retainAll({for (final t in tables) t.id});
        });
      }
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _openForm([TableData? table]) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _TableFormDialog(api: widget.api, table: table, groups: _groups),
    );
    if (saved == true) await _load();
  }

  Future<void> _openGroupForm([TableGroupData? group]) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _GroupFormDialog(api: widget.api, group: group),
    );
    if (saved == true) await _load();
  }

  /// Moves [group] one place up ([delta] -1) or down (+1).
  Future<void> _moveGroup(TableGroupData group, int delta) async {
    final ids = [for (final g in _groups) g.id];
    final from = ids.indexOf(group.id);
    final to = from + delta;
    if (to < 0 || to >= ids.length) return;
    ids
      ..removeAt(from)
      ..insert(to, group.id);
    await _run(() => widget.api.reorderGroups(ids));
  }

  Future<void> _deleteGroup(TableGroupData group) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete group ${group.name}?'),
        content: const Text('Its tables are kept without a group.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              key: const Key('group-delete-confirm'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (confirmed != true) return;
    await _run(() => widget.api.deleteGroup(group.id));
  }

  /// Runs an admin change, shows its error, and reloads.
  Future<void> _run(Future<void> Function() change) async {
    try {
      await change();
    } on ApiError catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
    await _load();
  }

  Future<void> _delete(TableData table) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete table ${table.number}?'),
        content: const Text('Orders already sent keep their table number.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              key: const Key('table-delete-confirm'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (confirmed != true) return;
    await _run(() => widget.api.delete(table.id));
  }

  void _toggle(TableData table) => setState(() {
        final selected = _selected ??= {};
        if (!selected.remove(table.id)) selected.add(table.id);
      });

  /// Selects all [tables] of a section, or clears them when all are selected.
  void _toggleAll(List<TableData> tables) => setState(() {
        final selected = _selected ??= {};
        final ids = [for (final t in tables) t.id];
        if (ids.every(selected.contains)) {
          selected.removeAll(ids);
        } else {
          selected.addAll(ids);
        }
      });

  Future<void> _deleteSelected() async {
    final ids = _selected?.toList() ?? const <int>[];
    if (ids.isEmpty) return;
    final count = ids.length == 1 ? '1 table' : '${ids.length} tables';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete $count?'),
        content: const Text('Orders already sent keep their table number.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              key: const Key('tables-delete-confirm'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _selected = null);
    await _run(() => widget.api.deleteMany(ids));
  }

  /// True when all, false when none, null when some of [tables] are selected.
  bool? _sectionState(List<TableData> tables) {
    final selected = _selected ?? const <int>{};
    final count = tables.where((t) => selected.contains(t.id)).length;
    if (count == 0) return false;
    return count == tables.length ? true : null;
  }

  /// The header of a group's section, or of "No group" when [group] is null.
  Widget _sectionHeader(BuildContext context, TableGroupData? group, int index,
      List<TableData> tables) {
    final selecting = _selected != null;
    final id = group == null ? 'none' : '${group.id}';
    return ListTile(
      key: Key('group-$id'),
      leading: selecting
          ? Checkbox(
              key: Key('group-check-$id'),
              tristate: true,
              value: _sectionState(tables),
              onChanged: tables.isEmpty ? null : (_) => _toggleAll(tables),
            )
          : Icon(group == null ? Icons.folder_off_outlined : Icons.folder_outlined),
      title: Text(group?.name ?? 'No group',
          style: Theme.of(context).textTheme.titleMedium),
      subtitle: Text(switch (tables.length) {
        0 => 'No tables',
        1 => '1 table',
        final n => '$n tables',
      }),
      onTap: selecting
          ? (tables.isEmpty ? null : () => _toggleAll(tables))
          : group == null
              ? null
              : () => _openGroupForm(group),
      trailing: group == null || selecting
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  key: Key('group-up-${group.id}'),
                  tooltip: 'Move up',
                  icon: const Icon(Icons.arrow_upward),
                  onPressed: index == 0 ? null : () => _moveGroup(group, -1),
                ),
                IconButton(
                  key: Key('group-down-${group.id}'),
                  tooltip: 'Move down',
                  icon: const Icon(Icons.arrow_downward),
                  onPressed: index == _groups.length - 1 ? null : () => _moveGroup(group, 1),
                ),
                IconButton(
                  key: Key('group-delete-${group.id}'),
                  tooltip: 'Delete group',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _deleteGroup(group),
                ),
              ],
            ),
    );
  }

  Widget _tableTile(TableData t) {
    final selecting = _selected != null;
    return ListTile(
      key: Key('table-${t.number}'),
      contentPadding: const EdgeInsets.only(left: 32, right: 16),
      leading: selecting
          ? Checkbox(
              key: Key('table-check-${t.number}'),
              value: _selected!.contains(t.id),
              onChanged: (_) => _toggle(t),
            )
          : CircleAvatar(child: Text(t.number, maxLines: 1)),
      title: Text(t.name ?? 'Table ${t.number}',
          style: t.active ? null : const TextStyle(decoration: TextDecoration.lineThrough)),
      subtitle: t.active ? null : Text('inactive', key: Key('table-subtitle-${t.number}')),
      onTap: selecting ? () => _toggle(t) : () => _openForm(t),
      onLongPress: selecting ? null : () => _toggle(t),
      trailing: selecting
          ? null
          : IconButton(
              key: Key('table-delete-${t.number}'),
              tooltip: 'Delete',
              icon: const Icon(Icons.delete_outline),
              onPressed: () => _delete(t),
            ),
    );
  }

  /// One section per group in admin order, then "No group" if it has tables
  /// (design D7). Tables keep the natural order of the list.
  List<Widget> _sections(BuildContext context, List<TableData> tables) {
    final groupIds = {for (final g in _groups) g.id};
    final ungrouped = [
      for (final t in tables)
        if (!groupIds.contains(t.groupId)) t,
    ];
    return [
      for (final (i, g) in _groups.indexed) ...() {
        final members = [
          for (final t in tables)
            if (t.groupId == g.id) t,
        ];
        return [_sectionHeader(context, g, i, members), for (final t in members) _tableTile(t)];
      }(),
      if (ungrouped.isNotEmpty) ...[
        _sectionHeader(context, null, -1, ungrouped),
        for (final t in ungrouped) _tableTile(t),
      ],
    ];
  }

  Widget _toolbar() {
    final selecting = _selected != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      // Flexible buttons: the phone theme's larger labels must fit 360 px at
      // 130 % text (change phone-friendly-ui).
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          if (selecting)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text('Tap tables or a group to select them',
                  style: Theme.of(context).textTheme.bodyMedium),
            )
          else ...[
            Flexible(
              child: TextButton.icon(
                key: const Key('table-select'),
                onPressed: _tables?.isEmpty ?? true ? null : () => setState(() => _selected = {}),
                icon: const Icon(Icons.checklist),
                label: const Text('Select'),
              ),
            ),
            Flexible(
              child: TextButton.icon(
                key: const Key('group-add'),
                onPressed: () => _openGroupForm(),
                icon: const Icon(Icons.add),
                label: const Text('Add group'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget? _selectionBar() {
    final selected = _selected;
    if (selected == null) return null;
    return SafeArea(
      child: Material(
        elevation: 8,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              Expanded(child: Text('${selected.length} selected', key: const Key('tables-selected-count'))),
              TextButton(
                key: const Key('table-select-cancel'),
                onPressed: () => setState(() => _selected = null),
                child: const Text('Cancel'),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                key: const Key('table-delete-selected'),
                onPressed: selected.isEmpty ? null : _deleteSelected,
                icon: const Icon(Icons.delete_outline),
                label: Text('Delete ${selected.length}'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tables = _tables;
    return Scaffold(
      floatingActionButton: _selected != null
          ? null
          : FloatingActionButton.extended(
              key: const Key('table-add'),
              onPressed: () => _openForm(),
              icon: const Icon(Icons.add),
              label: const Text('Add table'),
            ),
      bottomNavigationBar: _selectionBar(),
      body: _error != null
          ? Center(child: Text(_error!))
          : tables == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.only(bottom: 88),
                  children: [
                    _toolbar(),
                    if (tables.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(
                            child: Text(
                                'No tables yet. Waiters type the table by hand until you add some.')),
                      ),
                    ..._sections(context, tables),
                  ],
                ),
    );
  }
}

class _TableFormDialog extends StatefulWidget {
  const _TableFormDialog({required this.api, this.table, required this.groups});

  final TablesApi api;
  final TableData? table;
  final List<TableGroupData> groups;

  @override
  State<_TableFormDialog> createState() => _TableFormDialogState();
}

class _TableFormDialogState extends State<_TableFormDialog> {
  late final _number = TextEditingController(text: widget.table?.number);
  late final _name = TextEditingController(text: widget.table?.name);
  late bool _active = widget.table?.active ?? true;
  late int? _groupId = widget.table?.groupId;
  Map<String, String> _fieldErrors = {};
  String? _error;
  bool _busy = false;

  bool get _isNew => widget.table == null;

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
      _fieldErrors = {};
    });
    final number = _number.text.trim();
    final name = _name.text.trim().isEmpty ? null : _name.text.trim();
    try {
      if (_isNew) {
        await widget.api.create(number: number, name: name, groupId: _groupId);
      } else {
        await widget.api.update(widget.table!.id,
            number: number, name: name, active: _active, groupId: _groupId);
      }
      if (mounted) Navigator.pop(context, true);
    } on ApiError catch (e) {
      if (mounted) {
        setState(() {
          _fieldErrors = e.fieldErrors;
          _error = e.fieldErrors.isEmpty ? e.message : null;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: Text(_isNew ? 'Add table' : 'Edit table ${widget.table!.number}'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('table-number'),
              controller: _number,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              inputFormatters: [LengthLimitingTextInputFormatter(10)],
              decoration: InputDecoration(
                  labelText: 'Number',
                  helperText: 'Shown on orders and tickets',
                  errorText: _fieldErrors['number']),
            ),
            TextField(
              key: const Key('table-name'),
              controller: _name,
              inputFormatters: [LengthLimitingTextInputFormatter(60)],
              decoration: InputDecoration(
                  labelText: 'Name (optional)',
                  hintText: 'e.g. Terrace window',
                  errorText: _fieldErrors['name']),
            ),
            if (widget.groups.isNotEmpty)
              DropdownButtonFormField<int?>(
                key: const Key('table-group'),
                initialValue: _groupId,
                decoration: InputDecoration(
                    labelText: 'Group', errorText: _fieldErrors['groupId']),
                items: [
                  const DropdownMenuItem(value: null, child: Text('No group')),
                  for (final g in widget.groups)
                    DropdownMenuItem(value: g.id, child: Text(g.name)),
                ],
                onChanged: (v) => setState(() => _groupId = v),
              ),
            if (!_isNew)
              SwitchListTile(
                key: const Key('table-active'),
                title: const Text('Active'),
                subtitle: const Text('Inactive tables are hidden from waiters'),
                value: _active,
                onChanged: (v) => setState(() => _active = v),
              ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel')),
        FilledButton(
            key: const Key('table-save'),
            onPressed: _busy ? null : _save,
            child: const Text('Save')),
      ],
    );
  }
}

class _GroupFormDialog extends StatefulWidget {
  const _GroupFormDialog({required this.api, this.group});

  final TablesApi api;
  final TableGroupData? group;

  @override
  State<_GroupFormDialog> createState() => _GroupFormDialogState();
}

class _GroupFormDialogState extends State<_GroupFormDialog> {
  late final _name = TextEditingController(text: widget.group?.name);
  Map<String, String> _fieldErrors = {};
  String? _error;
  bool _busy = false;

  bool get _isNew => widget.group == null;

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
      _fieldErrors = {};
    });
    final name = _name.text.trim();
    try {
      if (_isNew) {
        await widget.api.createGroup(name);
      } else {
        await widget.api.renameGroup(widget.group!.id, name);
      }
      if (mounted) Navigator.pop(context, true);
    } on ApiError catch (e) {
      if (mounted) {
        setState(() {
          _fieldErrors = e.fieldErrors;
          _error = e.fieldErrors.isEmpty ? e.message : null;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(_isNew ? 'Add group' : 'Rename group ${widget.group!.name}'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('group-name'),
              controller: _name,
              autofocus: true,
              inputFormatters: [LengthLimitingTextInputFormatter(60)],
              decoration: InputDecoration(
                  labelText: 'Name',
                  hintText: 'e.g. Row 1 or Terrace',
                  errorText: _fieldErrors['name']),
              onSubmitted: (_) => _busy ? null : _save(),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel')),
        FilledButton(
            key: const Key('group-save'),
            onPressed: _busy ? null : _save,
            child: const Text('Save')),
      ],
    );
  }
}
