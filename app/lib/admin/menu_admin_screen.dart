import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/api_client.dart';
import '../menu/menu_browser.dart' show fillIndexes, itemFillColors, itemTextColor;
import '../settings/settings_models.dart';
import 'menu_admin_api.dart';

/// Width from which categories and items are shown side by side; below it they
/// are shown one after the other (the home shell's breakpoint).
const menuAdminWideBreakpoint = 720.0;

/// Admin: categories on the left, the selected category's items on the right;
/// on phones one after the other. Items of all types (food, drink, service) can
/// be mixed (spec menu-catalog).
class MenuAdminScreen extends StatefulWidget {
  const MenuAdminScreen({
    super.key,
    required this.api,
    this.pickImage = pickImageFromDevice,
    this.terms = Terms.standard,
    this.vatEnabled = false,
  });

  final MenuAdminApi api;
  final ImagePicker pickImage;

  /// The configured words for menu items (spec business-features).
  final Terms terms;

  /// The VAT rate is shown and editable only while VAT is turned on.
  final bool vatEnabled;

  @override
  State<MenuAdminScreen> createState() => _MenuAdminScreenState();
}

class _MenuAdminScreenState extends State<MenuAdminScreen> {
  List<AdminCategory>? _categories;
  List<AdminItem> _items = [];
  int? _selectedId;

  /// Narrow layout only: true while the items of [_selectedId] are shown.
  bool _showItems = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait([widget.api.categories(), widget.api.items()]);
      if (!mounted) return;
      setState(() {
        _categories = results[0] as List<AdminCategory>;
        _items = results[1] as List<AdminItem>;
        _error = null;
        if (!_categories!.any((c) => c.id == _selectedId)) {
          _selectedId = _categories!.isEmpty ? null : _categories!.first.id;
        }
      });
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _showError(Object e) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
    } on ApiError catch (e) {
      if (mounted) _showError(e);
    }
    await _load();
  }

  Future<void> _editCategory([AdminCategory? category]) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _NameDialog(
        title: category == null ? 'Add category' : 'Rename category',
        initial: category?.name,
      ),
    );
    if (name == null || name.trim().isEmpty) return;
    await _run(
      () => category == null
          ? widget.api.createCategory(name.trim())
          : widget.api.renameCategory(category.id, name.trim()),
    );
  }

  /// The palette index of each active item as the waiter view shows it, from
  /// the categories in display order with their active items in display order
  /// (design D7). With [automatic], chosen colours are ignored.
  Map<int, int> _fillIndexes({bool automatic = false}) => fillIndexes([
    for (final c in _categories!)
      for (final i in _items)
        if (i.categoryId == c.id && i.active)
          (id: i.id, fillColor: automatic ? null : i.fillColor),
  ]);

  /// The fill shown for an item without image: as in the waiter view, or the
  /// chosen colour of an inactive item; null = neutral.
  int? _effectiveFill(AdminItem item, Map<int, int> fills) =>
      fills[item.id] ?? validFillColor(item.fillColor);

  Future<void> _editItem([AdminItem? item]) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => ItemDialog(
        api: widget.api,
        categories: _categories!,
        categoryId: item?.categoryId ?? _selectedId!,
        item: item,
        pickImage: widget.pickImage,
        terms: widget.terms,
        vatEnabled: widget.vatEnabled,
        automaticFill: item == null ? null : _fillIndexes(automatic: true)[item.id],
      ),
    );
    if (saved == true) await _load();
  }

  /// Only items that were never ordered can be deleted; the others can be deactivated
  /// (spec menu-catalog, "Delete unused items, deactivate ordered ones").
  Future<void> _deleteItem(AdminItem item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${item.name}?'),
        content: Text(
          'The ${widget.terms.item.toLowerCase()} is removed for good. '
          'This is only possible if it was never ordered.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
            key: const Key('item-delete-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.api.deleteItem(item.id);
    } on ApiError catch (e) {
      if (!mounted) return;
      if (e.details['alreadyOrdered'] == true) {
        await _offerDeactivation(item, e.message);
      } else {
        _showError(e);
      }
    }
    await _load();
  }

  Future<void> _offerDeactivation(AdminItem item, String message) async {
    final deactivate = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Cannot delete ${item.name}'),
        content: Text(message),
        actions: item.active
            ? [
                TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
                FilledButton(
                  key: const Key('item-deactivate-instead'),
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Deactivate instead'),
                ),
              ]
            : [
                FilledButton(onPressed: () => Navigator.pop(context, false), child: const Text('OK')),
              ],
      ),
    );
    if (deactivate != true) return;
    try {
      await widget.api.updateItem(
        item.id,
        ItemInput(
          categoryId: item.categoryId,
          name: item.name,
          price: item.price,
          description: item.description ?? '',
          active: false,
          durationMin: item.durationMin,
          fillColor: item.fillColor,
        ),
      );
    } on ApiError catch (e) {
      if (mounted) _showError(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) return Center(child: Text(_error!));
    final categories = _categories;
    if (categories == null) return const Center(child: CircularProgressIndicator());

    // Measures the space next to the shell's navigation (change
    // mobile-menu-admin-tile-colors, design D1).
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= menuAdminWideBreakpoint) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(width: 280, child: _categoryList(categories)),
              const VerticalDivider(width: 1),
              Expanded(child: _itemList()),
            ],
          );
        }
        final selected = categories.where((c) => c.id == _selectedId).firstOrNull;
        if (!_showItems || selected == null) return _categoryList(categories);
        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) setState(() => _showItems = false);
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListTile(
                leading: IconButton(
                  key: const Key('menu-admin-back'),
                  tooltip: 'Categories',
                  icon: const Icon(Icons.arrow_back),
                  onPressed: () => setState(() => _showItems = false),
                ),
                title: Text(selected.name, style: Theme.of(context).textTheme.titleMedium),
              ),
              const Divider(height: 1),
              Expanded(child: _itemList()),
            ],
          ),
        );
      },
    );
  }

  Widget _categoryList(List<AdminCategory> categories) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          title: Text('Categories', style: Theme.of(context).textTheme.titleMedium),
          trailing: IconButton(
            key: const Key('category-add'),
            tooltip: 'Add category',
            icon: const Icon(Icons.add),
            onPressed: () => _editCategory(),
          ),
        ),
        Expanded(
          child: ReorderableListView(
            buildDefaultDragHandles: false,
            onReorderItem: (from, to) {
              final ids = [for (final c in categories) c.id];
              final moved = ids.removeAt(from);
              ids.insert(to, moved);
              _run(() => widget.api.reorderCategories(ids));
            },
            children: [
              for (final (i, c) in categories.indexed)
                ListTile(
                  key: Key('category-${c.id}'),
                  selected: c.id == _selectedId,
                  leading: ReorderableDragStartListener(
                    index: i,
                    child: const Icon(Icons.drag_indicator),
                  ),
                  title: Text(c.name),
                  onTap: () => setState(() {
                    _selectedId = c.id;
                    _showItems = true;
                  }),
                  trailing: PopupMenuButton<String>(
                    onSelected: (action) => action == 'rename'
                        ? _editCategory(c)
                        : _run(() => widget.api.deleteCategory(c.id)),
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'rename', child: Text('Rename')),
                      PopupMenuItem(value: 'delete', child: Text('Delete')),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _itemList() {
    if (_selectedId == null) return const Center(child: Text('Add a category to start.'));
    final items = _items.where((i) => i.categoryId == _selectedId).toList();
    final fills = _fillIndexes();
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('item-add'),
        onPressed: () => _editItem(),
        icon: const Icon(Icons.add),
        label: Text('Add ${widget.terms.item.toLowerCase()}'),
      ),
      body: items.isEmpty
          ? const Center(child: Text('No items in this category yet.'))
          : ReorderableListView(
              buildDefaultDragHandles: false,
              padding: const EdgeInsets.only(bottom: 88),
              onReorderItem: (from, to) {
                final ids = [for (final i in items) i.id];
                final moved = ids.removeAt(from);
                ids.insert(to, moved);
                _run(() => widget.api.reorderItems(_selectedId!, ids));
              },
              children: [
                for (final (index, item) in items.indexed)
                  ListTile(
                    key: Key('item-${item.id}'),
                    leading: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ReorderableDragStartListener(
                          index: index,
                          child: const Icon(Icons.drag_indicator),
                        ),
                        const SizedBox(width: 8),
                        _Thumbnail(
                          item: item,
                          url: widget.api.imageUrl,
                          fill: _effectiveFill(item, fills),
                        ),
                      ],
                    ),
                    title: Text(
                      item.name,
                      style: item.active
                          ? null
                          : const TextStyle(decoration: TextDecoration.lineThrough),
                    ),
                    subtitle: Text('CHF ${item.price}${item.active ? '' : ' · inactive'}'),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        PopupMenuButton<String>(
                          key: Key('item-menu-${item.id}'),
                          onSelected: (_) => _deleteItem(item),
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'delete', child: Text('Delete')),
                          ],
                        ),
                      ],
                    ),
                    onTap: () => _editItem(item),
                  ),
              ],
            ),
    );
  }
}

class _Thumbnail extends StatelessWidget {
  const _Thumbnail({required this.item, required this.url, this.fill});

  final AdminItem item;
  final String Function(String) url;

  /// Index into [itemFillColors] shown without image; null = neutral.
  final int? fill;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox.square(
        dimension: 48,
        child: item.imageUrl == null
            ? ColoredBox(
                key: Key('thumb-fill-${item.id}'),
                color: fill == null
                    ? Theme.of(context).colorScheme.surfaceContainerHighest
                    : itemFillColors[fill!],
                child: Icon(
                  Icons.image_outlined,
                  color: fill == null ? Theme.of(context).colorScheme.onSurfaceVariant : itemTextColor,
                ),
              )
            : Image.network(
                url(item.imageUrl!),
                key: Key('thumb-${item.id}'),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const Icon(Icons.broken_image),
              ),
      ),
    );
  }
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.title, this.initial});

  final String title;
  final String? initial;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _name = TextEditingController(text: widget.initial);

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        key: const Key('category-name'),
        controller: _name,
        autofocus: true,
        decoration: const InputDecoration(labelText: 'Name'),
        onSubmitted: (v) => Navigator.pop(context, v),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          key: const Key('category-save'),
          onPressed: () => Navigator.pop(context, _name.text),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// Create or edit an item, including its image.
class ItemDialog extends StatefulWidget {
  const ItemDialog({
    super.key,
    required this.api,
    required this.categories,
    required this.categoryId,
    required this.pickImage,
    this.item,
    this.terms = Terms.standard,
    this.vatEnabled = false,
    this.automaticFill,
  });

  final MenuAdminApi api;
  final List<AdminCategory> categories;
  final int categoryId;
  final AdminItem? item;
  final ImagePicker pickImage;
  final Terms terms;
  final bool vatEnabled;

  /// The item's colour by position for "Automatic"; null for new or inactive
  /// items, which have no position in the waiter view (design D5, D7).
  final int? automaticFill;

  @override
  State<ItemDialog> createState() => _ItemDialogState();
}

class _ItemDialogState extends State<ItemDialog> {
  late final _name = TextEditingController(text: widget.item?.name);
  late final _price = TextEditingController(text: widget.item?.price);
  late final _description = TextEditingController(text: widget.item?.description);
  late int _categoryId = widget.categoryId;

  late bool _active = widget.item?.active ?? true;
  late final _duration = TextEditingController(text: widget.item?.durationMin?.toString());
  late String _vatRate = widget.item?.vatRate ?? '8.1';

  /// Index into [itemFillColors]; null = automatic. Out-of-range values from a
  /// newer server are shown as automatic.
  late int? _fillColor = validFillColor(widget.item?.fillColor);

  /// The saved item, set after the first successful save so a failed image
  /// upload can be retried without creating the item twice.
  late AdminItem? _saved = widget.item;
  PickedImage? _newImage;
  bool _removeImage = false;

  Map<String, String> _fieldErrors = {};
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _price.dispose();
    _description.dispose();
    _duration.dispose();
    super.dispose();
  }

  Future<void> _chooseImage() async {
    final picked = await widget.pickImage();
    if (picked != null) {
      setState(() {
        _newImage = picked;
        _removeImage = false;
        _fieldErrors = {..._fieldErrors}..remove('file');
      });
    }
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
      _fieldErrors = {};
    });
    final input = ItemInput(
      categoryId: _categoryId,
      name: _name.text.trim(),
      price: _price.text.trim(),
      description: _description.text.trim(),
      active: _active,
      durationMin: int.tryParse(_duration.text.trim()),
      vatRate: widget.vatEnabled ? _vatRate : null,
      fillColor: _fillColor,
    );
    try {
      _saved = _saved == null
          ? await widget.api.createItem(input)
          : await widget.api.updateItem(_saved!.id, input);
      if (_newImage != null) {
        await widget.api.uploadImage(_saved!.id, _newImage!);
      } else if (_removeImage && _saved!.imageUrl != null) {
        await widget.api.removeImage(_saved!.id);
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

  Widget _preview() {
    final Widget image;
    if (_newImage != null) {
      image = Image.memory(
        Uint8List.fromList(_newImage!.bytes),
        key: const Key('image-preview'),
        fit: BoxFit.cover,
      );
    } else if (!_removeImage && _saved?.imageUrl != null) {
      image = Image.network(
        widget.api.imageUrl(_saved!.imageUrl!),
        key: const Key('image-preview'),
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => const Icon(Icons.broken_image),
      );
    } else {
      // The compact tile's colour: chosen, or automatic by position.
      final colors = Theme.of(context).colorScheme;
      final index = _fillColor ?? widget.automaticFill;
      final fill = index == null ? null : itemFillColors[index];
      image = ColoredBox(
        key: const Key('image-placeholder'),
        color: fill ?? colors.surfaceContainerHighest,
        child: Icon(
          Icons.image_outlined,
          size: 40,
          color: fill == null ? colors.onSurfaceVariant : itemTextColor,
        ),
      );
    }
    final hasImage = _newImage != null || (!_removeImage && _saved?.imageUrl != null);
    return Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox.square(dimension: 96, child: image),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              OutlinedButton.icon(
                key: const Key('image-choose'),
                onPressed: _busy ? null : _chooseImage,
                icon: const Icon(Icons.upload),
                label: Text(hasImage ? 'Replace image' : 'Choose image'),
              ),
              if (hasImage)
                TextButton(
                  key: const Key('image-remove'),
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                          _newImage = null;
                          _removeImage = true;
                        }),
                  child: const Text('Remove image'),
                ),
              Text('JPEG, PNG or WebP, max. 5 MB', style: Theme.of(context).textTheme.bodySmall),
              if (_fieldErrors['file'] != null)
                Text(
                  _fieldErrors['file']!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              const SizedBox(height: 8),
              Text('Tile colour without image', style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 4),
              _FillColorPicker(
                selected: _fillColor,
                automatic: widget.automaticFill,
                onChanged: _busy ? null : (i) => setState(() => _fillColor = i),
              ),
              if (_fieldErrors['fillColor'] != null)
                Text(
                  _fieldErrors['fillColor']!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final error = Theme.of(context).colorScheme.error;
    // Phones: use nearly the full width (change mobile-menu-admin-tile-colors, design D2).
    final narrow = MediaQuery.sizeOf(context).width < menuAdminWideBreakpoint;
    return AlertDialog(
      insetPadding: narrow
          ? const EdgeInsets.symmetric(horizontal: 12, vertical: 24)
          : const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
      title: Text(
        widget.item == null
            ? 'Add ${widget.terms.item.toLowerCase()}'
            : 'Edit ${widget.item!.name}',
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _preview(),
              const SizedBox(height: 12),
              TextField(
                key: const Key('item-name'),
                controller: _name,
                maxLength: 80,
                decoration: InputDecoration(labelText: 'Name', errorText: _fieldErrors['name']),
              ),
              TextField(
                key: const Key('item-price'),
                controller: _price,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'^\d{0,5}(\.\d{0,2})?')),
                ],
                decoration: InputDecoration(
                  labelText: 'Price',
                  prefixText: 'CHF ',
                  errorText: _fieldErrors['price'],
                ),
              ),
              TextField(
                key: const Key('item-duration'),
                controller: _duration,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  labelText: 'Duration (optional)',
                  suffixText: 'min',
                  errorText: _fieldErrors['durationMin'],
                ),
              ),
              if (widget.vatEnabled)
                DropdownButtonFormField<String>(
                  key: const Key('item-vat-rate'),
                  initialValue: vatRates.contains(_vatRate) ? _vatRate : '8.1',
                  decoration: InputDecoration(
                    labelText: 'VAT rate',
                    errorText: _fieldErrors['vatRate'],
                  ),
                  items: [
                    for (final r in vatRates) DropdownMenuItem(value: r, child: Text('$r %')),
                  ],
                  onChanged: (v) => setState(() => _vatRate = v ?? _vatRate),
                ),
              DropdownButtonFormField<int>(
                key: const Key('item-category'),
                initialValue: _categoryId,
                decoration: InputDecoration(
                  labelText: 'Category',
                  errorText: _fieldErrors['categoryId'],
                ),
                items: [
                  for (final c in widget.categories)
                    DropdownMenuItem(value: c.id, child: Text(c.name)),
                ],
                onChanged: (v) => setState(() => _categoryId = v ?? _categoryId),
              ),
              TextField(
                key: const Key('item-description'),
                controller: _description,
                maxLength: 200,
                decoration: InputDecoration(
                  labelText: 'Short description (optional)',
                  errorText: _fieldErrors['description'],
                ),
              ),
              SwitchListTile(
                key: const Key('item-active'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Active'),
                subtitle: Text(
                  'Inactive ${widget.terms.items.toLowerCase()} are not offered when taking orders',
                ),
                value: _active,
                onChanged: (v) => setState(() => _active = v),
              ),
              if (_error != null) Text(_error!, style: TextStyle(color: error)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, _saved != widget.item),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('item-save'),
          onPressed: _busy ? null : _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// "Automatic" plus the palette of compact tile fills (design D5).
class _FillColorPicker extends StatelessWidget {
  const _FillColorPicker({required this.selected, required this.onChanged, this.automatic});

  final int? selected;

  /// The automatic colour, shown as the fill of the "Automatic" circle.
  final int? automatic;
  final ValueChanged<int?>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget circle({
      required Key key,
      required String label,
      required int? value,
      required Color fill,
      Widget? child,
    }) {
      final isSelected = selected == value;
      return Tooltip(
        message: label,
        child: Semantics(
          label: label,
          selected: isSelected,
          button: true,
          child: InkResponse(
            key: key,
            radius: 18,
            onTap: onChanged == null ? null : () => onChanged!(value),
            child: Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: fill,
                shape: BoxShape.circle,
                border: Border.all(
                  color: isSelected ? colors.primary : colors.outline,
                  width: isSelected ? 3 : 1,
                ),
              ),
              child: child,
            ),
          ),
        ),
      );
    }

    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        circle(
          key: const Key('item-color-auto'),
          label: 'Automatic',
          value: null,
          fill: automatic == null ? colors.surface : itemFillColors[automatic!],
          child: Icon(
            selected == null ? Icons.check : Icons.auto_awesome,
            size: 16,
            color: automatic != null
                ? itemTextColor
                : selected == null
                ? colors.primary
                : colors.onSurfaceVariant,
          ),
        ),
        for (final (i, fill) in itemFillColors.indexed)
          circle(
            key: Key('item-color-$i'),
            label: 'Colour ${i + 1}',
            value: i,
            fill: fill,
            child: selected == i ? const Icon(Icons.check, size: 16, color: itemTextColor) : null,
          ),
      ],
    );
  }
}

/// [i] if it is an index into [itemFillColors], else null (automatic).
int? validFillColor(int? i) => i != null && i >= 0 && i < itemFillColors.length ? i : null;
