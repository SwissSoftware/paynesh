/// An item as offered to waiters (active items only).
class MenuItemData {
  MenuItemData({
    required this.id,
    required this.name,
    required this.price,
    this.description,
    this.imageUrl,
    this.durationMin,
    this.fillColor,
  });

  factory MenuItemData.fromJson(Map<String, dynamic> json) => MenuItemData(
    id: json['id'] as int,
    name: json['name'] as String,
    price: json['price'] as String,
    description: json['description'] as String?,
    imageUrl: json['imageUrl'] as String?,
    durationMin: json['durationMin'] as int?,
    fillColor: json['fillColor'] as int?,
  );

  final int id;
  final String name;

  /// CHF as delivered by the backend, e.g. "4.50" (no floating point).
  final String price;
  final String? description;
  final String? imageUrl;

  /// Optional for any item, e.g. how long a treatment takes.
  final int? durationMin;

  /// Index into `itemFillColors` chosen by an admin; null = automatic.
  final int? fillColor;
}

class MenuCategoryData {
  MenuCategoryData({required this.id, required this.name, required this.items});

  factory MenuCategoryData.fromJson(Map<String, dynamic> json) => MenuCategoryData(
    id: json['id'] as int,
    name: json['name'] as String,
    items: [
      for (final item in json['items'] as List) MenuItemData.fromJson(item as Map<String, dynamic>),
    ],
  );

  final int id;
  final String name;
  final List<MenuItemData> items;
}
