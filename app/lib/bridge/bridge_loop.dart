import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'bridge_api.dart';
import 'bridge_store.dart';
import 'escpos_status.dart';
import 'usb_printer_port.dart';

/// What happened to a job or test print on the USB printer.
typedef BridgePrintResult = ({BridgeOutcome outcome, String? reason});

/// What the bridge screen shows for one paired printer.
class BridgeLoopState {
  const BridgeLoopState({
    this.status = PrinterStates.unknown,
    this.statusDetail,
    this.waiting = 0,
    this.lastResult,
    this.serverError,
    this.removed = false,
  });

  /// The printer's state as last read over USB.
  final String status;
  final String? statusDetail;

  /// The printer's jobs waiting or being printed, from the last poll.
  final int waiting;

  /// e.g. "KITCHEN 0042: printed at 18:30" (set by the loop as text).
  final String? lastResult;

  /// Why the server could not be reached, while it cannot.
  final String? serverError;

  /// The printer was deleted or paired with another device: the loop stopped.
  final bool removed;

  BridgeLoopState copyWith({
    String? status,
    String? statusDetail,
    bool clearDetail = false,
    int? waiting,
    String? lastResult,
    String? serverError,
    bool clearServerError = false,
    bool? removed,
  }) => BridgeLoopState(
    status: status ?? this.status,
    statusDetail: clearDetail ? null : statusDetail ?? this.statusDetail,
    waiting: waiting ?? this.waiting,
    lastResult: lastResult ?? this.lastResult,
    serverError: clearServerError ? null : serverError ?? this.serverError,
    removed: removed ?? this.removed,
  );
}

/// Prints the server's jobs for one paired USB printer (change
/// add-escpos-printers, design D5, D6): every [pollInterval] it reads the
/// printer's status, reports it, and prints the job or test ticket it gets.
/// Per job: status before (offline, cover open, or paper end sends nothing),
/// data in chunks of [chunkSize], paper status after. A failed transfer after
/// the first chunk is unclear, before it nothing was sent. When the server is
/// unreachable it retries with growing pauses; when the server rejects the
/// token (printer deleted or paired elsewhere) it stops.
class BridgeLoop extends ChangeNotifier {
  BridgeLoop({
    required this.printer,
    required this.api,
    required this.port,
    this.pollInterval = const Duration(seconds: 2),
    this.statusTimeout = const Duration(seconds: 1),
    this.chunkSize = 4096,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final PairedPrinter printer;
  final BridgeApi api;
  final UsbPrinterPort port;
  final Duration pollInterval;
  final Duration statusTimeout;
  final int chunkSize;
  final DateTime Function() _now;

  BridgeLoopState _state = const BridgeLoopState();
  BridgeLoopState get state => _state;

  UsbPrinterConnection? _connection;
  Timer? _timer;
  bool _running = false;
  bool _busy = false;
  int _failures = 0;
  Future<void>? _activeRound;

  bool get running => _running;

  void start() {
    if (_running || _state.removed) return;
    _running = true;
    _schedule(Duration.zero);
  }

  Future<void> stop() async {
    _running = false;
    _timer?.cancel();
    _timer = null;
    await _activeRound;
    await _closeConnection();
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    stop();
    super.dispose();
  }

  void _schedule(Duration delay) {
    _timer?.cancel();
    if (!_running) return;
    _timer = Timer(delay, () async {
      await runOnce();
      if (_running && !_disposed && !_state.removed) _schedule(_nextDelay());
    });
  }

  /// [pollInterval] normally; 2, 4, 8, ... up to 30 s while the server cannot
  /// be reached.
  Duration _nextDelay() {
    if (_failures == 0) return pollInterval;
    final seconds = min(30, pow(2, _failures).toInt());
    return Duration(seconds: max(seconds, pollInterval.inSeconds));
  }

  void _set(BridgeLoopState state) {
    _state = state;
    // A round that was running when the screen closed ends quietly.
    if (!_disposed) notifyListeners();
  }

  /// One round: status, poll, and the job and test print the poll returned.
  Future<void> runOnce() async {
    if (_busy || _state.removed) return;
    _busy = true;
    final finished = Completer<void>();
    _activeRound = finished.future;
    try {
      final status = await _readStatus();
      final BridgePoll poll;
      try {
        poll = await api.poll(printer.token, status: status.reported, detail: status.detail);
      } on BridgeUnauthorized {
        await _stopRemoved();
        return;
      } on BridgeServerError catch (e) {
        _failures++;
        _set(_state.copyWith(status: status.state, statusDetail: status.detail, clearDetail: status.detail == null, serverError: e.message));
        return;
      }
      _failures = 0;
      _set(
        _state.copyWith(
          status: status.state,
          statusDetail: status.detail,
          clearDetail: status.detail == null,
          waiting: poll.waiting,
          clearServerError: true,
        ),
      );
      final job = poll.job;
      if (job != null) {
        final result = await printData(job.data);
        _set(_state.copyWith(lastResult: _describe('Ticket', result)));
        try {
          await api.jobResult(
            printer.token,
            job.id,
            attempt: job.attempt ?? 1,
            outcome: result.outcome,
            reason: result.reason,
          );
        } on BridgeUnauthorized {
          await _stopRemoved();
          return;
        } on BridgeServerError {
          // The server makes the job unclear after 60 s without a result; it is never printed twice.
        }
      }
      final test = poll.test;
      if (test != null) {
        final result = await printData(test.data);
        _set(_state.copyWith(lastResult: _describe('Test print', result)));
        try {
          await api.testResult(printer.token, test.id, outcome: result.outcome, reason: result.reason);
        } on BridgeUnauthorized {
          await _stopRemoved();
        } on BridgeServerError {
          // The admin's request times out and says so.
        }
      }
    } finally {
      _busy = false;
      _activeRound = null;
      finished.complete();
    }
  }

  String _describe(String what, BridgePrintResult r) {
    final t = _now();
    final time = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    return switch (r.outcome) {
      BridgeOutcome.printed => '$what printed at $time',
      BridgeOutcome.notSent => '$what waits: ${r.reason} ($time)',
      BridgeOutcome.unclear => '$what unclear: ${r.reason} ($time)',
    };
  }

  Future<void> _stopRemoved() async {
    _running = false;
    _timer?.cancel();
    await _closeConnection();
    _set(_state.copyWith(removed: true));
  }

  /// The open connection, opened now if needed; null when the printer is not
  /// connected to this device.
  Future<UsbPrinterConnection?> _open() async {
    if (_connection != null) return _connection;
    try {
      _connection = await port.open(printer.usb);
    } catch (_) {
      _connection = null;
    }
    return _connection;
  }

  Future<void> _closeConnection() async {
    final c = _connection;
    _connection = null;
    if (c != null) {
      try {
        await c.close();
      } catch (_) {}
    }
  }

  /// The printer's status: [state] for the screen, [reported] for the server
  /// (a printer that does not answer status requests but is connected counts
  /// as ready), and [detail] when it is not connected.
  Future<({String state, String reported, String? detail})> _readStatus() async {
    final c = await _open();
    if (c == null) {
      return (state: PrinterStates.offline, reported: PrinterStates.offline, detail: 'USB printer not connected');
    }
    try {
      final n1 = await _ask(c, 1);
      final state = n1 == null ? PrinterStates.unknown : interpretStatus(n1, await _ask(c, 2), await _ask(c, 4));
      return (state: state, reported: state == PrinterStates.unknown ? PrinterStates.ready : state, detail: null);
    } catch (_) {
      await _closeConnection();
      return (state: PrinterStates.offline, reported: PrinterStates.offline, detail: 'USB printer not connected');
    }
  }

  Future<int?> _ask(UsbPrinterConnection c, int n) async {
    await c.write(Uint8List.fromList(statusRequest(n)));
    return c.readByte(statusTimeout);
  }

  /// Prints [data] with the outcome rules of design D6.
  Future<BridgePrintResult> printData(Uint8List data) async {
    final c = await _open();
    if (c == null) return (outcome: BridgeOutcome.notSent, reason: 'printer offline');
    String before;
    try {
      final n1 = await _ask(c, 1);
      before = n1 == null ? PrinterStates.unknown : interpretStatus(n1, await _ask(c, 2), await _ask(c, 4));
    } catch (_) {
      await _closeConnection();
      return (outcome: BridgeOutcome.notSent, reason: 'printer offline');
    }
    if (PrinterStates.blocks(before)) {
      return (outcome: BridgeOutcome.notSent, reason: PrinterStates.reason(before));
    }
    for (var from = 0; from < data.length; from += chunkSize) {
      try {
        await c.write(Uint8List.sublistView(data, from, min(from + chunkSize, data.length)));
      } catch (_) {
        await _closeConnection();
        return from == 0
            ? (outcome: BridgeOutcome.notSent, reason: 'printer offline')
            : (outcome: BridgeOutcome.unclear, reason: 'USB connection lost while printing');
      }
    }
    int? paper;
    try {
      paper = before == PrinterStates.unknown ? null : await _ask(c, 4);
    } catch (_) {
      await _closeConnection();
      return (outcome: BridgeOutcome.unclear, reason: 'USB connection lost while printing');
    }
    if (interpretStatus(null, null, paper) == PrinterStates.paperEnd) {
      return (outcome: BridgeOutcome.unclear, reason: 'paper end while printing');
    }
    return (outcome: BridgeOutcome.printed, reason: null);
  }
}
