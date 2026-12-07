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
abstract class BridgeStore {
  factory BridgeStore.forPlatform() => kIsWeb ? _PreferencesBridgeStore() : _SecureBridgeStore();

  Future<List<PairedPrinter>> list();

  /// Adds or replaces the printer's pairing.
  Future<void> save(PairedPrinter printer);

  Future<void> remove(int printerId);
}

/// Stores all pairings as one JSON list.
abstract class _JsonBridgeStore implements BridgeStore {
  static const key = 'bridge_printers';

  Future<String?> readRaw();
  Future<void> writeRaw(String value);

  @override
  Future<List<PairedPrinter>> list() async {
    final raw = await readRaw();
    if (raw == null || raw.isEmpty) return [];
    try {
      return [for (final p in jsonDecode(raw) as List) PairedPrinter.fromJson(p as Map<String, dynamic>)];
    } catch (_) {
      return [];
    }
  }

  @override
  Future<void> save(PairedPrinter printer) async {
    final all = [for (final p in await list()) if (p.printerId != printer.printerId) p, printer];
    await writeRaw(jsonEncode([for (final p in all) p.toJson()]));
  }

  @override
  Future<void> remove(int printerId) async {
    final all = [for (final p in await list()) if (p.printerId != printerId) p];
    await writeRaw(jsonEncode([for (final p in all) p.toJson()]));
  }
}

class _PreferencesBridgeStore extends _JsonBridgeStore {
  @override
  Future<String?> readRaw() async => (await SharedPreferences.getInstance()).getString(_JsonBridgeStore.key);

  @override
  Future<void> writeRaw(String value) async =>
      (await SharedPreferences.getInstance()).setString(_JsonBridgeStore.key, value);
}

class _SecureBridgeStore extends _JsonBridgeStore {
  static const _storage = FlutterSecureStorage();

  @override
  Future<String?> readRaw() => _storage.read(key: _JsonBridgeStore.key);

  @override
  Future<void> writeRaw(String value) => _storage.write(key: _JsonBridgeStore.key, value: value);
}

class InMemoryBridgeStore extends _JsonBridgeStore {
  String? value;

  @override
  Future<String?> readRaw() async => value;

  @override
  Future<void> writeRaw(String value) async => this.value = value;
}
