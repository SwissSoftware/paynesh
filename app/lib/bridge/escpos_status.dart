/// ESC/POS real-time status as the print bridge reads it (change
/// add-escpos-printers, design D3, D6). The same table as the server's
/// `EscPosStatus`; both test against `testdata/escpos_status_vectors.json`.
library;

/// The printer states, as the server names them.
abstract final class PrinterStates {
  static const ready = 'ready';
  static const offline = 'offline';
  static const paperEnd = 'paper end';
  static const coverOpen = 'cover open';
  static const paperNearEnd = 'paper near end';
  static const unknown = 'unknown';

  /// Nothing may be sent in these states.
  static bool blocks(String state) => state == offline || state == coverOpen || state == paperEnd;

  /// The waiting reason the server shows for a blocking state.
  static String reason(String state) => switch (state) {
    coverOpen => 'cover open',
    paperEnd => 'paper end',
    _ => 'printer offline',
  };
}

/// `DLE EOT n`.
List<int> statusRequest(int n) => [0x10, 0x04, n];

bool validStatusByte(int? b) => b != null && (b & 0x93) == 0x12;

/// The state the answers to `DLE EOT 1`, `2`, and `4` mean; null or invalid
/// bytes tell nothing.
String interpretStatus(int? n1, int? n2, int? n4) {
  var any = false;
  var offline = false;
  var cover = false;
  var paperEnd = false;
  var nearEnd = false;
  if (validStatusByte(n1)) {
    any = true;
    offline = n1! & 0x08 != 0;
  }
  if (validStatusByte(n2)) {
    any = true;
    cover = n2! & 0x04 != 0;
    paperEnd = n2 & 0x20 != 0;
  }
  if (validStatusByte(n4)) {
    any = true;
    paperEnd |= n4! & 0x60 != 0;
    nearEnd = n4 & 0x0C != 0;
  }
  if (!any) return PrinterStates.unknown;
  if (cover) return PrinterStates.coverOpen;
  if (paperEnd) return PrinterStates.paperEnd;
  if (offline) return PrinterStates.offline;
  return nearEnd ? PrinterStates.paperNearEnd : PrinterStates.ready;
}
