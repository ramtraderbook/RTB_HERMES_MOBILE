// Service wrapper for the optional cron job run-history endpoint.
//
// Hermes Dashboard may expose GET /api/cron/jobs/:id/runs returning a list of
// execution records. This client probes that endpoint and gracefully degrades
// to an empty list with a human-readable reason when the gateway does not
// support it (HTTP 404 / 405 / parse error).
//
// Auth pattern replicates DashboardClient._authHeaders() — reads the SPA
// session token from the dashboard homepage and sends it as
// X-Hermes-Session-Token, which is how all dashboard-only endpoints work.
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../utils/transport_privacy.dart';
import 'origin_bound_http_client.dart';

/// How a finished run's result reached its destination, from the
/// `delivery_outcome` Hermes reports for a cron execution. Null (no verdict)
/// when the server did not report one: legacy servers keep today's behaviour.
enum CronDeliveryState { delivered, failed, unconfirmed }

/// One cron run's verdict, parsed from what Hermes 1.0.4 puts in the runs
/// payload: `execution_outcome: {status, delivery_outcome?}` on a session row
/// (`cron.py::_with_execution_outcomes`) and the ledger attempt's own `status`
/// + `delivery_outcome` (also what `latest_execution` carries in the job list).
class CronRunOutcome {
  /// Execution status as the server reported it, lower-cased (`completed`,
  /// `failed`, `cancelled`…); empty when the server only reported delivery.
  final String status;
  final String? deliveryOutcome;

  const CronRunOutcome({required this.status, this.deliveryOutcome});

  /// Delivery verdict, or null when the server said nothing about delivery.
  CronDeliveryState? get delivery => deliveryStateOf(deliveryOutcome);

  static CronDeliveryState? deliveryStateOf(Object? raw) {
    final value = raw?.toString().trim().toLowerCase() ?? '';
    if (value.isEmpty) return null;
    if (const {'delivered', 'queued', 'sent', 'ok', 'success'}.contains(value)) {
      return CronDeliveryState.delivered;
    }
    if (const {
      'failed',
      'delivery_failed',
      'failure',
      'error',
    }.contains(value)) {
      return CronDeliveryState.failed;
    }
    // Anything else the server reported (`suppressed`, `unknown`…) is not a
    // confirmed delivery and not a failure.
    return CronDeliveryState.unconfirmed;
  }

  /// Null when [raw] carries neither an execution outcome nor a delivery
  /// outcome, which is every row of a server older than Hermes 1.0.4.
  static CronRunOutcome? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final row = raw.cast<Object?, Object?>();
    final nestedRaw = row['execution_outcome'];
    final nested = nestedRaw is Map
        ? nestedRaw.cast<Object?, Object?>()
        : const <Object?, Object?>{};
    final status = _text(nested['status']) ?? _text(row['status']);
    final delivery =
        _text(nested['delivery_outcome']) ?? _text(row['delivery_outcome']);
    if (status == null && delivery == null) return null;
    return CronRunOutcome(
      status: (status ?? '').toLowerCase(),
      deliveryOutcome: delivery,
    );
  }

  static String? _text(Object? value) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? null : text;
  }
}

/// Result of a cron run-history fetch. Either a list of runs or a
/// human-readable reason why history is unavailable.
sealed class CronRunsResult {
  const CronRunsResult();
}

class CronRunsData extends CronRunsResult {
  final List<Map<String, dynamic>> runs;
  const CronRunsData(this.runs);
}

class CronRunsUnavailable extends CronRunsResult {
  final String reason;
  const CronRunsUnavailable(this.reason);
}

class CronRunsClient {
  /// Reads through the existing authenticated Dashboard client. A preview is
  /// usable only when exactly one output row falls in the execution window.
  static Future<String?> executionPreview({
    required Future<Map<String, dynamic>> Function(String) apiGet,
    required String jobId,
    required String profile,
    required double? claimedAt,
    required double? finishedAt,
  }) async {
    if (claimedAt == null || finishedAt == null || finishedAt < claimedAt) {
      return null;
    }
    try {
      final query = Uri(
        queryParameters: {
          'limit': '20',
          if (profile.isNotEmpty && profile != 'default') 'profile': profile,
        },
      ).query;
      final data = await apiGet(
        'cron/jobs/${Uri.encodeComponent(jobId)}/runs?$query',
      ).timeout(const Duration(seconds: 3));
      final rows = data['runs'] ?? data['data'];
      if (rows is! List) return null;
      final matches = <Map>[];
      for (final row in rows.whereType<Map>()) {
        final id = row['id'];
        final time = row['ended_at'];
        if (row['source'] == 'cron_output' &&
            id is String &&
            id.isNotEmpty &&
            time is num &&
            time >= claimedAt &&
            time <= finishedAt) {
          matches.add(row);
        }
      }
      if (matches.length != 1) return null;
      // A metadata row in the same second may be another completed attempt,
      // not a companion for this output. A timestamp cannot prove ownership.
      final output = matches.single;
      final second = (output['ended_at'] as num).floor();
      if (rows.whereType<Map>().any((row) =>
          !identical(row, output) &&
          row['ended_at'] is num &&
          (row['ended_at'] as num).floor() == second)) {
        return null;
      }
      final preview = output['preview'];
      return preview is String && preview.trim().isNotEmpty ? preview : null;
    } catch (_) {
      return null;
    }
  }

  final String baseUrl;
  final http.Client _http;
  String? _token;

  static const _kTimeout = Duration(seconds: 10);

  CronRunsClient({
    required String host,
    int port = 9119,
    bool useHttps = false,
    http.Client? httpClientOverride,
  }) : baseUrl = TransportPrivacy.requireAllowed(
         '${useHttps ? 'https' : 'http'}://$host:$port',
       ),
       _http = OriginBoundHttpClient(httpClientOverride);

  Future<String?> _getToken() async {
    if (_token != null) return _token;
    try {
      final res = await _http.get(Uri.parse('$baseUrl/')).timeout(_kTimeout);
      if (res.statusCode != 200) return null;
      final match = RegExp(
        r'window\.__HERMES_SESSION_TOKEN__="([^"]+)";',
      ).firstMatch(res.body);
      _token = match?.group(1);
      return _token;
    } catch (e) {
      debugPrint('[cron-runs] excepción silenciada (se devuelve null): $e');
      return null;
    }
  }

  /// Fetches run history for [jobId].
  ///
  /// Returns [CronRunsData] with the list (possibly empty) if the endpoint
  /// is available and responds with a parseable list.
  /// Returns [CronRunsUnavailable] with a reason if the gateway does not
  /// support the endpoint or an error occurs.
  Future<CronRunsResult> fetchRuns(String jobId) async {
    final token = await _getToken();
    if (token == null) {
      return const CronRunsUnavailable(
        'History unavailable: could not get the dashboard token.',
      );
    }

    try {
      final headers = {
        'X-Hermes-Session-Token': token,
        'Content-Type': 'application/json',
      };
      final res = await _http
          .get(
            Uri.parse('$baseUrl/api/cron/jobs/$jobId/runs'),
            headers: headers,
          )
          .timeout(_kTimeout);

      if (res.statusCode == 404 || res.statusCode == 405) {
        return const CronRunsUnavailable(
          'History not available in this gateway version.',
        );
      }
      if (res.statusCode == 401) {
        _token = null;
        return const CronRunsUnavailable(
          'No access to history: invalid session token.',
        );
      }
      if (res.statusCode != 200) {
        return CronRunsUnavailable(
          'History unavailable (HTTP ${res.statusCode}).',
        );
      }

      final decoded = jsonDecode(res.body);
      List<dynamic> rawList;
      if (decoded is List<dynamic>) {
        rawList = decoded;
      } else if (decoded is Map<String, dynamic> &&
          decoded['data'] is List<dynamic>) {
        rawList = decoded['data'] as List<dynamic>;
      } else if (decoded is Map<String, dynamic> &&
          decoded['runs'] is List<dynamic>) {
        rawList = decoded['runs'] as List<dynamic>;
      } else {
        return const CronRunsUnavailable(
          'History not available in this gateway version.',
        );
      }

      final runs = rawList.whereType<Map<String, dynamic>>().toList();
      return CronRunsData(runs);
    } on Exception catch (e) {
      return CronRunsUnavailable('Error loading history: $e');
    }
  }

  void close() => _http.close();
}
