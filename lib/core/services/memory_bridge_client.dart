import 'dart:convert';

import 'connection_manager.dart';

class MemoryObservation {
  final String id, title, content, topicKey, createdAt, domain;
  MemoryObservation.fromJson(Map<String, dynamic> json)
    : id = '${json['id']}',
      title = json['title'] as String,
      content = json['content'] as String,
      topicKey = json['topic_key'] as String,
      createdAt = json['created_at'] as String,
      domain = json['domain'] as String? ?? '';
}

class MemorySearchResult {
  final String status;
  final String? message;
  final List<MemoryObservation> results;
  MemorySearchResult.fromJson(Map<String, dynamic> json)
    : status = json['status'] as String,
      message = json['message'] as String?,
      results = (json['results'] as List<dynamic>? ?? [])
          .map((e) => MemoryObservation.fromJson(e as Map<String, dynamic>))
          .toList();
}

class MemoryStatus {
  final String store;
  final String? message;
  final int pending, failed, published, review;
  MemoryStatus.fromJson(Map<String, dynamic> json)
    : store = json['store'] as String,
      message = json['message'] as String?,
      pending = (json['outbox'] as Map<String, dynamic>)['pending'] as int,
      failed = (json['outbox'] as Map<String, dynamic>)['failed'] as int,
      published = (json['outbox'] as Map<String, dynamic>)['published'] as int,
      review = (json['outbox'] as Map<String, dynamic>)['review'] as int;
}

class MemoryProvenance {
  final String? profile, domain, session, conversation, claimedSource;
  MemoryProvenance.fromJson(Map<String, dynamic> json)
    : profile = json['profile'] as String?, domain = json['domain'] as String?,
      session = json['session'] as String?, conversation = json['conversation'] as String?,
      claimedSource = json['claimed_source'] as String?;
}

class MemoryDetail {
  final String status;
  final String? message;
  final MemoryObservation? observation;
  final MemoryProvenance? provenance;
  MemoryDetail.fromJson(Map<String, dynamic> json)
    : status = json['status'] as String, message = json['message'] as String?,
      observation = json['observation'] is Map<String, dynamic> ? MemoryObservation.fromJson(json['observation'] as Map<String, dynamic>) : null,
      provenance = json['provenance'] is Map<String, dynamic> ? MemoryProvenance.fromJson(json['provenance'] as Map<String, dynamic>) : null;
}

class MemoryRequestResult {
  final String status;
  final String? reason;
  bool get success => status == 'queued' || status == 'recorded';
  MemoryRequestResult.fromJson(Map<String, dynamic> json)
    : status = json['status'] is String ? json['status'] as String : 'denied',
      reason = json['reason'] is String
          ? json['reason'] as String
          : json['reasons'] is List && (json['reasons'] as List).isNotEmpty && (json['reasons'] as List).first is String
              ? (json['reasons'] as List).first as String
              : json['detail'] is String ? json['detail'] as String : null;
}

class MemoryBridgeClient {
  final DashboardClient _dashboard;
  MemoryBridgeClient(this._dashboard);
  static const _base = 'plugins/rtb_memory_bridge';

  Future<MemoryStatus> status() async => MemoryStatus.fromJson(await _dashboard.apiGet('$_base/status'));

  Future<MemoryDetail> get(String id) async => MemoryDetail.fromJson(await _dashboard.apiGet('$_base/observations/${Uri.encodeComponent(id)}'));

  Future<MemoryRequestResult> request(String id, String action, {bool confirm = false, String note = ''}) async {
    if (!const {'archive', 'dispute', 'correct', 'request_deletion'}.contains(action)) {
      throw ArgumentError.value(action, 'action');
    }
    try {
      return MemoryRequestResult.fromJson(await _dashboard.apiPost('$_base/observations/${Uri.encodeComponent(id)}/$action', body: {'confirm': confirm, 'note': note}));
    } on DashboardHttpException catch (error) {
      if (error.statusCode < 400) rethrow;
      dynamic decoded;
      try {
        decoded = jsonDecode(error.body);
      } on FormatException {
        return MemoryRequestResult.fromJson({});
      }
      if (error.statusCode >= 500) rethrow;
      return MemoryRequestResult.fromJson(decoded is Map<String, dynamic> ? decoded : {});
    }
  }
  Future<MemorySearchResult> search(String query, String domain, {int? limit}) async {
    final params = <String, String>{'q': query, 'domain': domain, if (limit != null) 'limit': '$limit'};
    final json = await _dashboard.apiGet('plugins/rtb_memory_bridge/search?${Uri(queryParameters: params).query}');
    return MemorySearchResult.fromJson(json);
  }
}
