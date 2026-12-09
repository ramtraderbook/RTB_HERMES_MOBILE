// The paged transcript read Artefactos uses across conversations: Desktop's
// `getSessionMessages(id, profile, {limit, offset, order: 'oldest',
// includeCompacted: true})`, with inline images off and a byte bound.
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';

final class _Recording extends DashboardClient {
  _Recording() : super(host: '127.0.0.1', port: 1, manualToken: 'unused');

  final endpoints = <String>[];
  final budgets = <int?>[];
  Map<String, dynamic>? response;

  Map<String, dynamic> _page() => response ?? {
    'messages': [
      {'role': 'assistant', 'content': 'MEDIA:/tmp/a.png'},
    ],
    'pagination': {'limit': 100, 'offset': 0, 'returned': 1},
  };

  @override
  Future<Map<String, dynamic>> apiGet(
    String endpoint, {
    bool retried = false,
  }) async {
    endpoints.add(endpoint);
    budgets.add(null);
    return _page();
  }

  @override
  Future<Map<String, dynamic>> apiGetBounded(
    String endpoint, {
    required int maxBytes,
    bool retried = false,
  }) async {
    endpoints.add(endpoint);
    budgets.add(maxBytes);
    return _page();
  }
}

void main() {
  test('Hermes 1.0 cursor metadata and projected rows remain readable', () async {
    final client = _Recording()..response = {
      'session_id': 'logical', 'profile': 'work',
      'messages': [
        {'role': 'user', 'content': 'model text', 'display_content': 'visible text'},
        {'role': 'assistant', 'content': 'answer', 'preview': 'short'},
      ],
      'pagination': {'limit': 120, 'offset': 0, 'order': 'latest', 'returned': 2, 'has_more': true, 'next_cursor': 'opaque'},
    };
    final page = await client.getSessionMessagesPage('logical', limit: 120);
    expect(page.hasPagination, isTrue);
    expect(page.returned, 2);
    expect(page.messages.first['display_content'], 'visible text');
    expect(page.messages.last['preview'], 'short');
    expect(page.messages.last.containsKey('display_kind'), isFalse);
  });

  test('default read is unchanged: latest page, inline images', () async {
    final client = _Recording();
    await client.getSessionMessagesPage('s 1', limit: 120);
    final query = Uri.parse(client.endpoints.single).queryParameters;
    expect(Uri.parse(client.endpoints.single).path, 'sessions/s%201/messages');
    expect(query['order'], 'latest');
    expect(query['include_compacted'], 'true');
    expect(query.containsKey('inline_images'), isFalse);
    expect(client.budgets.single, isNull);
  });

  test('oldest first, no inline images, bounded, for a profile', () async {
    final client = _Recording();
    final page = await client.getSessionMessagesPage(
      's1',
      profile: 'work',
      limit: 100,
      offset: 200,
      oldestFirst: true,
      inlineImages: false,
      maxBodyBytes: 4096,
    );
    final query = Uri.parse(client.endpoints.single).queryParameters;
    expect(query, {
      'limit': '100',
      'order': 'oldest',
      'offset': '200',
      'include_compacted': 'true',
      'inline_images': 'false',
      'profile': 'work',
    });
    expect(client.budgets.single, 4096);
    expect(page.messages, hasLength(1));
  });
}
