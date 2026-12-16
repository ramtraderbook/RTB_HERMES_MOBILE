import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/active_chat_service.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/in_memory_compression_restore_storage.dart';
import 'support/test_api_client.dart';
/// Serves the `order=latest` pages a recovery transcript walk reads, with two
/// knobs the production read has to survive: a page that stops announcing
/// pagination after the first one, and a row that lands at the head while the
/// walk is already reading older pages.
class _RecoveryVerdictServer {
  _RecoveryVerdictServer({required this.rows, this.dropPaginationFromOffset});

  final List<Map<String, dynamic>> rows;
  final int? dropPaginationFromOffset;

  /// Added at the head (the end of the chronological list) right after the
  /// next newest page is answered.
  Map<String, dynamic>? insertAfterNextNewestPage;

  /// Like [insertAfterNextNewestPage], but right after the next page at
  /// [insertAfterOffset] is answered (a row stored mid-walk, past page one).
  Map<String, dynamic>? insertAfterOffsetRow;
  int? insertAfterOffset;
  final requests = <Uri>[];

  http.Client client() => MockClient((request) async {
    requests.add(request.url);
    final limit = int.parse(request.url.queryParameters['limit'] ?? '120');
    final offset = int.parse(request.url.queryParameters['offset'] ?? '0');
    final end = math.max(0, rows.length - offset);
    final start = math.max(0, end - limit);
    final page = rows.sublist(start, end);
    final drop =
        dropPaginationFromOffset != null &&
        offset >= dropPaginationFromOffset!;
    final body = <String, Object?>{
      'object': 'list',
      'session_id': 'stored-chat',
      'data': page,
      if (!drop)
        'pagination': {
          'limit': limit,
          'offset': offset,
          'order': 'latest',
          'returned': page.length,
        },
    };
    final pending = insertAfterNextNewestPage;
    if (pending != null && offset == 0) {
      insertAfterNextNewestPage = null;
      rows.add(pending);
    }
    final pendingAtOffset = insertAfterOffsetRow;
    if (pendingAtOffset != null && offset == insertAfterOffset) {
      insertAfterOffsetRow = null;
      rows.add(pendingAtOffset);
    }
    return http.Response(
      jsonEncode(body),
      200,
      headers: {'content-type': 'application/json'},
    );
  });
}
List<Map<String, dynamic>> _rows(int count, {int from = 1}) => [
  for (var index = from; index < from + count; index++)
    {
      'id': index,
      'message_id': 'msg-$index',
      'role': index.isOdd ? 'user' : 'assistant',
      'content': 'msg $index',
    },
];
ActiveChat _chat(
  String id,
  http.Client client, {
  required int transcriptPageSizeForTesting,
}) => ActiveChat(
  compressionRestoreStore: testCompressionRestoreStore(),
  transcriptPageSizeForTesting: transcriptPageSizeForTesting,
  connection: SavedConnection(
    kind: InstanceKind.vps,
    id: id,
    label: id,
    host: '127.0.0.1',
    port: 8642,
    apiKey: 'fixture',
  ),
  sessionId: 'stored-chat',
  sessionTitle: 'Pagination',
  notifications: null,
  onTerminal: () {},
  api: testApiClient(baseUrl: 'http://127.0.0.1:8642', httpClient: client),
  allowUnownedDesktopSnapshotForTesting: true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  group('durable send confirmation without a Desktop gateway', () {
    Future<ActiveChat> openRestOnly(
      String id,
      _RecoveryVerdictServer server,
    ) async {
      final chat = _chat(
        id,
        server.client(),
        transcriptPageSizeForTesting: 500,
      );
      addTearDown(chat.dispose);
      await chat.loadMessages();
      return chat;
    }

    Map<String, dynamic> userRow(int id, String content) => {
      'id': id,
      'message_id': 'msg-$id',
      'role': 'user',
      'content': content,
    };

    test('a short complete transcript without the prompt is still false '
        '(the card must show)', () async {
      final server = _RecoveryVerdictServer(rows: _rows(3));
      final chat = await openRestOnly('rest-short-absent', server);

      expect(
        await chat.durableTranscriptHasNewestPromptForTesting(
          'mensaje no guardado',
        ),
        isFalse,
      );
    });

    test('a long, fully paginated transcript without the prompt is still '
        'false', () async {
      final server = _RecoveryVerdictServer(rows: _rows(1200));
      final chat = await openRestOnly('rest-long-absent', server);

      expect(
        await chat.durableTranscriptHasNewestPromptForTesting(
          'mensaje no guardado',
        ),
        isFalse,
      );
    });

    test(
      'a long transcript with the prompt in its oldest page is true',
      () async {
        final server = _RecoveryVerdictServer(
          rows: [userRow(1, 'mensaje antiguo'), ..._rows(1199, from: 2)],
        );
        final chat = await openRestOnly('rest-long-present', server);

        expect(
          await chat.durableTranscriptHasNewestPromptForTesting(
            'mensaje antiguo',
          ),
          isTrue,
        );
      },
    );

    test('pagination that disappears after the newest page is unknown, not '
        'false', () async {
      final server = _RecoveryVerdictServer(
        rows: _rows(1200),
        dropPaginationFromOffset: 500,
      );
      final chat = await openRestOnly('rest-truncated', server);

      expect(
        await chat.durableTranscriptHasNewestPromptForTesting(
          'mensaje no guardado',
        ),
        isNull,
      );
    });

    // Hallazgo 3 de la revisión independiente: el recorrido del veredicto
    // pasaba por el lookahead de compactación y fijaba su ancla en la página
    // terminal, con la vista aún en la primera. El siguiente «cargar
    // anteriores» iba al Dashboard desde esa ancla, fallaba y apagaba para
    // siempre el historial archivado.
    test('the verdict walk leaves the compacted-history scroll '
        'untouched', () async {
      final server = _RecoveryVerdictServer(
        rows: [
          userRow(1, '[CONTEXT COMPACTION] resumen anterior'),
          ..._rows(1199, from: 2),
        ],
      );
      final chat = await openRestOnly('rest-compacted-scroll', server);

      expect(
        await chat.durableTranscriptHasNewestPromptForTesting(
          'mensaje no guardado',
        ),
        isFalse,
      );
      expect(await chat.loadEarlierMessages(), isTrue);
      expect(await chat.loadEarlierMessages(), isTrue);

      // The oldest gateway page starts at a compaction carrier: archived
      // display rows still precede it.
      expect(chat.hasEarlierMessages, isTrue);
    });

    // Solo la relectura de cabecera lo ve: el prompt se guarda después de
    // servirse la última página, así que ninguna página se solapa con otra.
    test('the prompt stored after the last page is read is not reported as '
        'missing (#239)', () async {
      final server = _RecoveryVerdictServer(rows: _rows(1200));
      final chat = await openRestOnly('rest-after-last-page', server);
      server
        ..insertAfterOffset = 1000
        ..insertAfterOffsetRow = userRow(1201, 'mensaje enviado');

      expect(
        await chat.durableTranscriptHasNewestPromptForTesting(
          'mensaje enviado',
        ),
        isNot(isFalse),
      );
    });

    test('the prompt stored at the head while older pages are read is not '
        'reported as missing (#239)', () async {
      final server = _RecoveryVerdictServer(rows: _rows(1200));
      final chat = await openRestOnly('rest-shifted', server);
      // The newest page is answered without it; the server stores the prompt
      // right after, so every older offset shifts by one and the walk never
      // sees the row it is looking for.
      server.insertAfterNextNewestPage = userRow(1201, 'mensaje enviado');

      expect(
        await chat.durableTranscriptHasNewestPromptForTesting(
          'mensaje enviado',
        ),
        isNot(isFalse),
      );
    });
  });
}
