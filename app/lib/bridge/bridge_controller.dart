import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'bridge_api.dart';
import 'bridge_loop.dart';
import 'bridge_store.dart';
import 'usb_printer_port.dart';

/// Owns the USB print loops for the lifetime of the app, independently of
/// whether the bridge status screen is open.
class BridgeController extends ChangeNotifier {
  BridgeController({
    required this.store,
    required this.port,
    this.httpClient,
    this.pollInterval = const Duration(seconds: 2),
  }) {
    store.addListener(_storeChanged);
  }

  final BridgeStore store;
  final UsbPrinterPort port;
  final http.Client? httpClient;
  final Duration pollInterval;

  final Map<int, BridgeLoop> _loops = {};
  Future<void>? _tail;
  int _revision = 0;
  bool _enabled = false;
  bool _disposed = false;
  bool _hasContext = false;
  String? _businessCode;
  String _baseUrl = '';

  List<BridgeLoop> get loops => List.unmodifiable(_loops.values);

  /// Applies a server/business context. Each loop captures its server URL so
  /// a later business change cannot send an existing token to the new host.
  Future<void> setContext({
    required String baseUrl,
    required String? businessCode,
    required bool enabled,
    bool migrateLegacy = false,
    bool quarantineLegacy = false,
  }) {
    if (_hasContext && _baseUrl == baseUrl && _businessCode == businessCode && _enabled == enabled) {
      return _enqueue(_sync);
    }
    _enabled = false;
    final revision = ++_revision;
    return _enqueue(() async {
      if (_disposed || revision != _revision) return;
      if (_loops.isNotEmpty) await _stopAll();
      if (revision != _revision) return;
      try {
        final scope = businessCode == null ? null : '$businessCode:${Uri.encodeComponent(baseUrl)}';
        await store.setBusinessScope(
          scope, migrateLegacy: migrateLegacy, quarantineLegacy: quarantineLegacy,
        );
      } catch (_) {
        return;
      }
      if (_disposed || revision != _revision) return;
      _baseUrl = baseUrl;
      _businessCode = businessCode;
      _hasContext = true;
      _enabled = enabled;
      await _sync();
    });
  }

  Future<void> forget(BridgeLoop loop) => store.remove(loop.printer.printerId);

  void _storeChanged() {
    if (!_disposed && _enabled) unawaited(_enqueue(_sync).catchError((Object _) {}));
  }

  Future<void> _enqueue(Future<void> Function() action) {
    final result = _tail == null ? Future<void>.sync(action) : _tail!.then((_) => action());
    final tail = result.catchError((Object _) {});
    _tail = tail;
    tail.whenComplete(() {
      if (identical(_tail, tail)) _tail = null;
    });
    return result;
  }

  Future<void> _sync() async {
    if (_disposed) return;
    if (!_enabled) {
      if (_loops.isNotEmpty) await _stopAll();
      return;
    }

    final revision = _revision;
    final List<PairedPrinter> printers;
    try {
      printers = await store.list();
    } catch (_) {
      return;
    }
    if (_disposed || !_enabled || revision != _revision) return;
    final baseUrl = _baseUrl;
    final desired = {for (final printer in printers) printer.printerId: printer};
    for (final entry in _loops.entries.toList()) {
      final printer = desired[entry.key];
      if (printer == null || !_samePairing(entry.value.printer, printer)) {
        _loops.remove(entry.key);
        entry.value.removeListener(_loopChanged);
        await entry.value.stop();
        entry.value.dispose();
        if (_disposed || !_enabled || revision != _revision) return;
      }
    }
    for (final printer in printers) {
      if (_loops.containsKey(printer.printerId)) continue;
      final loop = BridgeLoop(
        printer: printer,
        api: BridgeApi(baseUrl: () => baseUrl, httpClient: httpClient),
        port: port,
        pollInterval: pollInterval,
      )..addListener(_loopChanged);
      _loops[printer.printerId] = loop;
      loop.start();
    }
    if (!_disposed) notifyListeners();
  }

  bool _samePairing(PairedPrinter a, PairedPrinter b) =>
      a.name == b.name && a.token == b.token && a.usb == b.usb;

  Future<void> _stopAll() async {
    final loops = _loops.values.toList();
    _loops.clear();
    for (final loop in loops) {
      loop.removeListener(_loopChanged);
      await loop.stop();
      loop.dispose();
    }
    if (loops.isNotEmpty && !_disposed) notifyListeners();
  }

  void _loopChanged() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    store.removeListener(_storeChanged);
    final loops = _loops.values.toList();
    _loops.clear();
    for (final loop in loops) {
      loop
        ..removeListener(_loopChanged)
        ..dispose();
    }
    super.dispose();
  }
}