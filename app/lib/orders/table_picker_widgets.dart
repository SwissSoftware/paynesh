import 'package:flutter/material.dart';

import '../admin/tables_api.dart';

/// Configured tables as chips, with an optional selected table and open-order
/// counts.
class TablePickerChips extends StatelessWidget {
  const TablePickerChips({
    super.key,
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

/// "All" plus one tab per group, and a star for the selected favorite group.
class TableGroupTabs extends StatelessWidget {
  const TableGroupTabs({
    super.key,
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
                  // One semantics node with the tab's label for tap and long press.
                  MergeSemantics(
                    child: GestureDetector(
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
