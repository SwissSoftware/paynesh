import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// The server no longer accepts the bridge token: the printer was deleted or
/// paired with another device (change add-escpos-printers, design D5).
class BridgeUnauthorized implements Exception {
  @override
  String toString() => 'printer removed or paired elsewhere';
}

/// The server could not be reached, or answered with an error.
class BridgeServerError implements Exception {
  BridgeServerError(this.status, this.message);

  /// 0 when the server could not be reached.
  final int status;
  final String message;

  @override
  String toString() => message;
}

/// What the bridge reports about a job or a test print.
enum BridgeOutcome {
  printed('PRINTED'),
  notSent('NOT_SENT'),
  unclear('UNCLEAR');

  const BridgeOutcome(this.api);

  final String api;
}

/// A job or test ticket to print: [data] are the ESC/POS bytes. [attempt] is
/// null for a test print, whose [id] is text.
typedef BridgeDelivery = ({String id, int? attempt, Uint8List data});

/// The answer to a poll: the job to print now, a test ticket, and how many of
/// the printer's jobs wait or are being printed.
typedef BridgePoll = ({BridgeDelivery? job, BridgeDelivery? test, int waiting});

/// The server's print bridge endpoints (change add-escpos-printers, design
/// D5, D8), authenticated with `Authorization: Bridge <token>`. Independent of
/// the staff session, so the bridge keeps running without a login.
class BridgeApi {
  /// [baseUrl] is read for every request, so a changed server address applies at once.
  BridgeApi({required this.baseUrl, http.Client? httpClient}) : _http = httpClient ?? http.Client();

  final String Function() baseUrl;
  final http.Client _http;

  /// Reports the printer's [status] (ready, offline, paper end, cover open,
  /// paper near end, unknown) and takes the next job and test print.
  Future<BridgePoll> poll(String token, {required String status, String? detail}) async {
    final json = await _post(token, '/bridge/poll', {'status': status, 'statusDetail': ?detail}) as Map<String, dynamic>;
    BridgeDelivery? delivery(Object? j) => j is Map<String, dynamic>
        ? (id: '${j['id']}', attempt: j['attempt'] as int?, data: base64Decode(j['data'] as String))
        : null;
    return (job: delivery(json['job']), test: delivery(json['test']), waiting: json['waiting'] as int? ?? 0);
  }

  /// Reports what happened to job [id] in [attempt].
  Future<void> jobResult(
    String token,
    String id, {
    required int attempt,
    required BridgeOutcome outcome,
    String? reason,
    String? status,
  }) => _post(token, '/bridge/jobs/$id/result', {
    'attempt': attempt,
    'outcome': outcome.api,
    'reason': ?reason,
    'status': ?status,
  });

  /// Reports what happened to test print [id].
  Future<void> testResult(String token, String id, {required BridgeOutcome outcome, String? reason}) =>
      _post(token, '/bridge/tests/$id/result', {'outcome': outcome.api, 'reason': ?reason});

  Future<dynamic> _post(String token, String path, Map<String, dynamic> body) async {
    final http.Response response;
    try {
      response = await _http.post(
        Uri.parse('${baseUrl()}$path'),
        headers: {
          'Authorization': 'Bridge $token',
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
        body: jsonEncode(body),
      );
    } catch (_) {
      throw BridgeServerError(0, 'No connection to the server');
    }
    if (response.statusCode == 401) throw BridgeUnauthorized();
    if (response.statusCode >= 400) {
      String message = 'Server error ${response.statusCode}';
      try {
        message = (jsonDecode(utf8.decode(response.bodyBytes)) as Map)['detail'] as String? ?? message;
      } catch (_) {}
      throw BridgeServerError(response.statusCode, message);
    }
    return response.body.isEmpty ? null : jsonDecode(utf8.decode(response.bodyBytes));
  }
}
