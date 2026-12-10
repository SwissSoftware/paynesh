import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../admin/printers_api.dart' show UsbIdentity, usbIdentityFromJson, usbIdentityToJson;

/// A USB printer paired with this device: its bridge token and the USB
/// printer it prints on (change add-escpos-printers, design D4).
class PairedPrinter {
  PairedPrinter({required this.printerId, required this.name, required this.token, required this.usb});

  factory PairedPrinter.fromJson(Map<String, dynamic> json) => PairedPrinter(
    printerId: json['printerId'] as int,
    name: json['name'] as String,
    token: json['token'] as String,
    usb: usbIdentityFromJson(json['usb'])!,
  );

  final int printerId;
  final String name;
  final String token;
  final UsbIdentity usb;

  Map<String, dynamic> toJson() => {
    'printerId': printerId,
    'name': name,
    'token': token,
    'usb': usbIdentityToJson(usb),
  };
}

/// The bridge tokens of this device: browser storage on web, Keystore-encrypted
/// storage in the Android app (design D4). Kept apart from the staff session,
/// so logging out does not stop the bridge.
abstract class BridgeStore extends ChangeNotifier {
  factory BridgeStore.forPlatform() => kIsWeb ? _PreferencesBridgeStore() : _SecureBridgeStore();

  BridgeStore();

  Future<List<PairedPrinter>> list();

  /// Selects the business whose bridge tokens this device may use.
  Future<void> setBusinessScope(String? businessCode, {bool migrateLegacy = false, bool quarantineLegacy = false});

  /// Adds or replaces the printer's pairing.
  Future<void> save(PairedPrinter printer);

  Future<void> remove(int printerId);
}

/// Stores all pairings as one JSON list.
abstract class _JsonBridgeStore extends BridgeStore {
  static const key = 'bridge_printers';
  static const _unassignedKey = 'bridge_printers_unassigned';

  String? _businessCode;

  String get _activeKey => _businessCode == null ? key : '${key}_${_businessCode!}';

  Future<String?> readRaw(String key);
  Future<void> writeRaw(String key, String value);
  Future<void> removeRaw(String key);

  @override
  Future<void> setBusinessScope(String? businessCode, {bool migrateLegacy = false, bool quarantineLegacy = false}) async {
    if (quarantineLegacy && await readRaw(key) != null) {
      await writeRaw(_unassignedKey, 'true');
    }
    if (businessCode == _businessCode) return;
    if (businessCode != null && migrateLegacy && await readRaw(_unassignedKey) == null) {
      final scopedKey = '${key}_$businessCode';
      if (await readRaw(scopedKey) == null) {
        final legacy = await readRaw(key);
        if (legacy != null) {
          await writeRaw(scopedKey, legacy);
          await removeRaw(key);
        }
      }
    }
    _businessCode = businessCode;
    notifyListeners();
  }

  @override
  Future<List<PairedPrinter>> list() async {
    return _listAt(_activeKey);
  }

  Future<List<PairedPrinter>> _listAt(String key) async {
    final raw = await readRaw(key);
    if (raw == null || raw.isEmpty) return [];
    try {
      return [for (final p in jsonDecode(raw) as List) PairedPrinter.fromJson(p as Map<String, dynamic>)];
    } catch (_) {
      return [];
    }
  }

  @override
  Future<void> save(PairedPrinter printer) async {
    final key = _activeKey;
    final all = [for (final p in await _listAt(key)) if (p.printerId != printer.printerId) p, printer];
    await writeRaw(key, jsonEncode([for (final p in all) p.toJson()]));
    notifyListeners();
  }

  @override
  Future<void> remove(int printerId) async {
    final key = _activeKey;
    final all = [for (final p in await _listAt(key)) if (p.printerId != printerId) p];
    await writeRaw(key, jsonEncode([for (final p in all) p.toJson()]));
    notifyListeners();
  }
}

class _PreferencesBridgeStore extends _JsonBridgeStore {
  @override
  Future<String?> readRaw(String key) async => (await SharedPreferences.getInstance()).getString(key);

  @override
  Future<void> writeRaw(String key, String value) async => (await SharedPreferences.getInstance()).setString(key, value);

  @override
  Future<void> removeRaw(String key) async => (await SharedPreferences.getInstance()).remove(key);
}

class _SecureBridgeStore extends _JsonBridgeStore {
  static const _storage = FlutterSecureStorage();

  @override
  Future<String?> readRaw(String key) => _storage.read(key: key);

  @override
  Future<void> writeRaw(String key, String value) => _storage.write(key: key, value: value);

  @override
  Future<void> removeRaw(String key) => _storage.delete(key: key);
}

class InMemoryBridgeStore extends _JsonBridgeStore {
  String? value;
  final Map<String, String> scopedValues = {};

  @override
  Future<String?> readRaw(String key) async => key == _JsonBridgeStore.key ? value : scopedValues[key];

  @override
  Future<void> writeRaw(String key, String value) async {
    if (key == _JsonBridgeStore.key) {
      this.value = value;
    } else {
      scopedValues[key] = value;
    }
  }

  @override
  Future<void> removeRaw(String key) async {
    if (key == _JsonBridgeStore.key) {
      value = null;
    } else {
      scopedValues.remove(key);
    }
  }
}
