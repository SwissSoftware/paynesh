import '../api/api_client.dart';

/// A table of the restaurant. [number] is what orders store as their table.
/// [groupId] is null for tables without a group.
class TableData {
  TableData({required this.id, required this.number, this.name, this.active = true, this.groupId});

  factory TableData.fromJson(Map<String, dynamic> json) => TableData(
        id: json['id'] as int,
        number: json['number'] as String,
        name: json['name'] as String?,
        active: json['active'] as bool? ?? true,
        groupId: json['groupId'] as int?,
      );

  final int id;
  final String number;
  final String? name;
  final bool active;
  final int? groupId;
}

/// A group of tables, such as a row or an area (change add-table-groups).
class TableGroupData {
  TableGroupData({required this.id, required this.name});

  factory TableGroupData.fromJson(Map<String, dynamic> json) =>
      TableGroupData(id: json['id'] as int, name: json['name'] as String);

  final int id;
  final String name;
}

class TablesApi {
  TablesApi(this._api);

  final ApiClient _api;

  /// Active tables for taking orders, sorted by number ("2" before "10").
  Future<List<TableData>> active() async => [
        for (final json in await _api.get('/tables') as List)
          TableData.fromJson(json as Map<String, dynamic>),
      ];

  /// All table groups in the order set by the admin (waiters and admins).
  Future<List<TableGroupData>> groups() async => [
        for (final json in await _api.get('/table-groups') as List)
          TableGroupData.fromJson(json as Map<String, dynamic>),
      ];

  /// All tables, including inactive ones (admin).
  Future<List<TableData>> list() async => [
        for (final json in await _api.get('/admin/tables') as List)
          TableData.fromJson(json as Map<String, dynamic>),
      ];

  Future<void> create({required String number, String? name, int? groupId}) =>
      _api.post('/admin/tables', {'number': number, 'name': name, 'groupId': groupId});

  /// A null [groupId] removes the table from its group.
  Future<void> update(int id,
          {required String number, String? name, required bool active, int? groupId}) =>
      _api.put('/admin/tables/$id',
          {'number': number, 'name': name, 'active': active, 'groupId': groupId});

  Future<void> delete(int id) => _api.delete('/admin/tables/$id');

  /// Deletes all given tables or none; tables that no longer exist are skipped.
  Future<void> deleteMany(List<int> ids) => _api.post('/admin/tables/delete', {'ids': ids});

  // --- groups (admin)

  Future<List<TableGroupData>> adminGroups() async => [
        for (final json in await _api.get('/admin/table-groups') as List)
          TableGroupData.fromJson(json as Map<String, dynamic>),
      ];

  Future<void> createGroup(String name) => _api.post('/admin/table-groups', {'name': name});

  Future<void> renameGroup(int id, String name) =>
      _api.put('/admin/table-groups/$id', {'name': name});

  /// [ids] lists every group once, in the Order.
  Future<void> reorderGroups(List<int> ids) =>
      _api.put('/admin/table-groups/order', {'ids': ids});

  /// The group's tables are kept without a group.
  Future<void> deleteGroup(int id) => _api.delete('/admin/table-groups/$id');
}
