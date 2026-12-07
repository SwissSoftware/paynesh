import 'package:file_picker/file_picker.dart';

import '../api/api_client.dart';

class AdminCategory {
  AdminCategory({required this.id, required this.name});

  factory AdminCategory.fromJson(Map<String, dynamic> json) =>
      AdminCategory(id: json['id'] as int, name: json['name'] as String);

  final int id;
  final String name;
}

class AdminItem {
  AdminItem({
    required this.id,
    required this.categoryId,
    required this.name,
    required this.price,
    required this.active,
    this.description,
    this.imageUrl,
    this.durationMin,
    this.vatRate = '8.1',
    this.fillColor,
  });

  factory AdminItem.fromJson(Map<String, dynamic> json) => AdminItem(
        id: json['id'] as int,
        categoryId: json['categoryId'] as int,
        name: json['name'] as String,
        price: json['price'] as String,
        active: json['active'] as bool,
        description: json['description'] as String?,
        imageUrl: json['imageUrl'] as String?,
        durationMin: json['durationMin'] as int?,
        vatRate: json['vatRate'] as String? ?? '8.1',
        fillColor: json['fillColor'] as int?,
      );

  final int id;
  final int categoryId;
  final String name;
  final String price;
  final bool active;
  final String? description;
  final String? imageUrl;

  /// Optional for any item, in minutes.
  final int? durationMin;

  /// Percentage such as "8.1"; only shown while VAT is turned on.
  final String vatRate;

  /// Index into `itemFillColors`; null = automatic by position.
  final int? fillColor;
}

/// The VAT rates an item can have (spec menu-catalog, "VAT rate per item").
const vatRates = ['8.1', '2.6', '3.8', '0.0'];

class ItemInput {
  ItemInput({
    required this.categoryId,
    required this.name,
    required this.price,
    required this.description,
    required this.active,
    this.durationMin,
    this.vatRate,
    this.fillColor,
  });

  final int categoryId;
  final String name;
  final String price;
  final String description;
  final bool active;
  final int? durationMin;

  /// Null keeps the current rate (8.1 % for a new item).
  final String? vatRate;

  /// Index into `itemFillColors`; null = automatic. Always sent, so null resets
  /// the colour (change mobile-menu-admin-tile-colors, design D4).
  final int? fillColor;

  Map<String, dynamic> toJson() => {
        'categoryId': categoryId,
        'name': name,
        'price': price,
        'description': description,
        'active': active,
        'durationMin': ?durationMin,
        'vatRate': ?vatRate,
        'fillColor': fillColor,
      };
}

/// An image chosen by the admin, not yet uploaded.
class PickedImage {
  PickedImage(this.bytes, this.filename);
  final List<int> bytes;
  final String filename;
}

typedef ImagePicker = Future<PickedImage?> Function();

Future<PickedImage?> pickImageFromDevice() async {
  final file = await FilePicker.pickFile(type: FileType.image);
  if (file == null) return null;
  return PickedImage(await file.readAsBytes(), file.name);
}

class MenuAdminApi {
  MenuAdminApi(this.api);

  final ApiClient api;

  Future<List<AdminCategory>> categories() async => [
        for (final c in await api.get('/admin/categories') as List)
          AdminCategory.fromJson(c as Map<String, dynamic>),
      ];

  Future<void> createCategory(String name) => api.post('/admin/categories', {'name': name});

  Future<void> renameCategory(int id, String name) =>
      api.put('/admin/categories/$id', {'name': name});

  Future<void> deleteCategory(int id) => api.delete('/admin/categories/$id');

  Future<void> reorderCategories(List<int> ids) =>
      api.put('/admin/categories/order', {'ids': ids});

  Future<List<AdminItem>> items() async => [
        for (final i in await api.get('/admin/items') as List)
          AdminItem.fromJson(i as Map<String, dynamic>),
      ];

  Future<AdminItem> createItem(ItemInput input) async => AdminItem.fromJson(
      await api.post('/admin/items', input.toJson()) as Map<String, dynamic>);

  Future<AdminItem> updateItem(int id, ItemInput input) async => AdminItem.fromJson(
      await api.put('/admin/items/$id', input.toJson()) as Map<String, dynamic>);

  /// 409 with `alreadyOrdered` if the item was ordered; it can only be deactivated then.
  Future<void> deleteItem(int id) => api.delete('/admin/items/$id');

  Future<void> reorderItems(int categoryId, List<int> ids) =>
      api.put('/admin/categories/$categoryId/items/order', {'ids': ids});

  Future<void> uploadImage(int itemId, PickedImage image) =>
      api.upload('/admin/items/$itemId/image', image.bytes, image.filename);

  Future<void> removeImage(int itemId) => api.delete('/admin/items/$itemId/image');

  String imageUrl(String path) => api.resolve(path);
}
