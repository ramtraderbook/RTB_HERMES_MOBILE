import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hermes_android/core/screens/chat_screen.dart';
import 'package:hermes_android/core/services/active_chat_service.dart';
import 'package:hermes_android/core/services/app_lock.dart';
import 'package:hermes_android/core/services/approval_policy.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/font_size_service.dart';
import 'package:hermes_android/core/services/notifications/notification_service.dart';
import 'package:hermes_android/core/services/secure_storage.dart';
import 'package:hermes_android/core/services/sftp_transfer_service.dart';
import 'package:hermes_android/core/services/ssh_manager.dart';
import 'package:hermes_android/core/services/ssh_session_service.dart';
import 'package:hermes_android/core/widgets/generated_image_card.dart';
import 'package:hermes_android/core/widgets/attachment_card.dart';
import 'package:hermes_android/main.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/in_memory_compression_restore_storage.dart';
import 'support/test_api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/core/widgets/chat/chat_markdown_body.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

Widget host(String data, {bool streaming = false}) => MaterialApp(
  localizationsDelegates: Strings.localizationsDelegates,
  supportedLocales: Strings.supportedLocales,
  theme: AppTheme.hermesRedDark,
  home: Scaffold(body: SingleChildScrollView(child: ChatMarkdownBody(data: data, isStreaming: streaming, enableDetails: true))),
);

final connection = SavedConnection(id: 'details-test', label: 'Details', host: 'example.invalid', port: 443, apiKey: 'test-key', useHttps: true, kind: InstanceKind.vps);
const session = Session(id: 'details-session', title: 'Details', model: 'hermes-agent', source: 'api_server', messageCount: 2, isActive: false, preview: '', startedAt: 0);

Future<ActiveChatService> pumpChat(WidgetTester tester, String answer, {ChatPerformanceProbe? probe, List<Map<String, dynamic>>? generatedMedia}) async {
  SharedPreferences.setMockInitialValues({'onboarding_done': true});
  final messenger = TestWidgetsFlutterBinding.instance.defaultBinaryMessenger;
  for (final name in ['plugins.it_nomads.com/flutter_secure_storage', 'dexterous.com/flutter/local_notifications', 'flutter_foreground_task/background']) {
    messenger.setMockMethodCallHandler(MethodChannel(name), (_) async => null);
  }
  messenger.setMockMethodCallHandler(const MethodChannel('flutter_foreground_task/methods'), (call) async => call.method == 'isRunningService' ? false : null);
  final prefs = await SharedPreferences.getInstance();
  final manager = await ConnectionManager.create(prefs);
  final secure = SecureStorage();
  final active = ActiveChatService(attachDesktopRuntimeOnLoad: false, compressionRestoreStore: testCompressionRestoreStore());
  final chat = active.attach(connection: connection, sessionId: session.id, sessionTitle: session.title, sessionSnapshot: session, api: testApiClient(baseUrl: 'https://example.invalid', httpClient: MockClient((_) async => http.Response('unused', 500))), attachDesktopRuntimeOnLoad: false, disableForegroundKeepAlive: true);
  chat.internalMessagesForTesting = [{'role': 'assistant', 'content': answer, '_generatedImages': ?generatedMedia}, {'role': 'user', 'content': 'Question'}];
  chat.messagesLoaded = true;
  await tester.pumpWidget(HermesApp(connManager: manager, appLock: AppLockService(prefs), approvalPolicy: ApprovalPolicyService(prefs), fontSize: FontSizeService(prefs), sshManager: SshManager(secure, manager), sftpTransfers: SftpTransferService(SshManager(secure, manager), NotificationService(prefs)), sshSessions: SshSessionService(SshManager(secure, manager)), notifications: NotificationService(prefs), activeChats: active));
  await tester.pump();
  await tester.pump(const Duration(seconds: 4));
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 500));
  Navigator.of(tester.element(find.byType(Navigator).first)).push(PageRouteBuilder<void>(transitionDuration: Duration.zero, pageBuilder: (_, _, _) => ChatScreen(connection: connection, session: session, performanceProbe: probe)));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  return active;
}

void main() {
  test('unsafe or incomplete details remain in baseline projection', () {
    for (final text in [
      '<details>\n<summary>MEDIA:https://example.invalid/video.mp4?token=secret</summary>\nBody\n</details>',
      '<details>\n<summary>More</summary>\nMEDIA:https://example.invalid/video.mp4?token=secret',
      '<details>\n<summary>More</summary>\nhttps://www.youtube.com/watch?v=abcdefghijk\n</details>',
    ]) {
      final pieces = splitChatDetails(text);
      expect(pieces, [(text: text, details: false)]);
    }
  });

  test('whole-reply fences and media keep every details section baseline', () {
    for (final text in [
      '    ```\n<details>\n<summary>More</summary>\n    ```\nMEDIA:https://example.invalid/video.mp4?token=secret\n</details>',
      '~~~dart\ncode\n~~~\n<details>\n<summary>More</summary>\nBody\n</details>',
      'MEDIA:https://example.invalid/video.mp4?token=secret\n<details>\n<summary>More</summary>\nBody\n</details>',
    ]) {
      expect(splitChatDetails(text), [(text: text, details: false)]);
    }
  });

  test('media inside details stays in baseline projection', () {
    for (final body in ['MEDIA:https://example.invalid/video.mp4?token=secret', '/home/test/.hermes/cache/images/example.png']) {
      final pieces = splitChatDetails('<details>\n<summary>More</summary>\n$body\n</details>');
      expect(pieces.any((piece) => piece.details), isFalse);
    }
  });

  testWidgets('inline details mention preserves Markdown', (tester) async {
    await tester.pumpWidget(host('Use `<details>` with **bold** text.'));
    expect(find.byType(ChatMarkdownBlock), findsOneWidget);
  });

  testWidgets('open details start expanded', (tester) async {
    await tester.pumpWidget(host('<details open>\n<summary>More</summary>\nVisible\n</details>'));
    expect(find.textContaining('Visible'), findsOneWidget);
  });

  testWidgets('expanded details disable embeds', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ChatMarkdownBody(data: '<details open>\n<summary>More</summary>\nSafe text\n</details>', embeds: true, enableDetails: true))));
    final block = tester.widget<ChatMarkdownBlock>(find.byType(ChatMarkdownBlock).last);
    expect(block.embeds, isFalse);
  });
  testWidgets('main chat projects an image alongside collapsible details', (tester) async {
    final active = await pumpChat(tester, '/home/test/.hermes/cache/images/example.png\n\n<details>\n<summary>More</summary>\nSecret\n</details>');
    expect(find.byType(GeneratedImageCard), findsOneWidget);
    expect(find.text('More'), findsOneWidget);
    expect(find.textContaining('Secret'), findsNothing);
    await tester.tap(find.text('More'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('Secret'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    active.dispose();
    await tester.pump(const Duration(minutes: 5));
  });

  testWidgets('main chat with indented fences preserves signed video projection', (tester) async {
    const source = 'https://example.invalid/video.mp4?sig=example';
    const answer = '    ```\n<details>\n<summary>Case summary</summary>\n    ```\nMEDIA:$source\n</details>';
    final active = await pumpChat(tester, answer, generatedMedia: [
      {'media_kind': 'video', 'kind': 'https', 'source': source, 'tool_call_id': 'video-case'},
    ]);
    expect(find.byWidgetPredicate((widget) => widget is Semantics && widget.properties.label == 'Case summary' && widget.properties.button == true), findsNothing);
    expect(find.textContaining('MEDIA:', findRichText: true), findsNothing);
    expect(find.textContaining('sig=example', findRichText: true), findsNothing);
    final cards = find.byType(GeneratedMediaAttachmentCard);
    expect(cards, findsOneWidget);
    expect(tester.widget<GeneratedMediaAttachmentCard>(cards).reference.source, source);
    await tester.pumpWidget(const SizedBox.shrink());
    active.dispose();
    await tester.pump(const Duration(minutes: 5));
  });

  testWidgets('main chat retains chunked projection for a long details reply', (tester) async {
    final probe = ChatPerformanceProbe();
    final paragraph = List.filled(90, 'A stable paragraph for chunking.').join(' ');
    final active = await pumpChat(tester, '${List.filled(8, paragraph).join('\n\n')}\n\n<details>\n<summary>Long details</summary>\nSecret\n</details>', probe: probe);
    expect(probe.terminalProjectionComputations, greaterThan(1));
    await tester.pumpWidget(const SizedBox.shrink());
    active.dispose();
    await tester.pump(const Duration(minutes: 5));
  });
  testWidgets('details are accessible and expand nested Markdown', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(host('<details>\n<summary>More</summary>\n\n**Secret**\n</details>'));
    expect(find.text('More'), findsOneWidget);
    expect(find.textContaining('Secret'), findsNothing);
    expect(tester.getSemantics(find.text('More')), matchesSemantics(label: 'More', isButton: true, hasExpandedState: true, isExpanded: false, hasTapAction: true));
    await tester.tap(find.text('More'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('Secret'), findsOneWidget);
    expect(tester.getSemantics(find.text('More')), matchesSemantics(label: 'More', isButton: true, hasExpandedState: true, isExpanded: true, hasTapAction: true));
    semantics.dispose();
  });

  testWidgets('unclosed details stay plain text', (tester) async {
    await tester.pumpWidget(host('<details>\n<summary>More</summary>\nUnclosed'));
    expect(find.byType(ExpansionTile), findsNothing);
    expect(find.textContaining('Unclosed'), findsOneWidget);
    expect(find.byType(ChatMarkdownBlock), findsOneWidget);
  });

  testWidgets('long collapsed content is not built', (tester) async {
    final body = List.filled(500, 'Long paragraph with **markdown**.').join('\n\n');
    await tester.pumpWidget(host('<details>\n<summary>Long</summary>\n$body\n</details>'));
    expect(find.text('Long'), findsOneWidget);
    expect(find.textContaining('Long paragraph'), findsNothing);
    expect(find.byType(ChatMarkdownBlock), findsNothing);
  });

  testWidgets('streamed incomplete details stay text until closed', (tester) async {
    const partial = '<details>\n<summary>Streaming</summary>\nBody';
    await tester.pumpWidget(host(partial, streaming: true));
    expect(find.byType(ChatMarkdownBlock), findsOneWidget);
    expect(find.text('Streaming'), findsNothing);
    await tester.pumpWidget(host('$partial\n</details>', streaming: true));
    await tester.pump();
    expect(find.text('Streaming'), findsOneWidget);
    expect(find.textContaining('Body'), findsNothing);
    await tester.tap(find.text('Streaming'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('Body'), findsOneWidget);
  });

  testWidgets('direct markdown blocks retain baseline rendering', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.hermesRedDark,
      home: const Scaffold(body: ChatMarkdownBlock(data: '''<details>
<summary>Projected</summary>

**Hidden**
</details>''')),
    ));
    expect(find.byType(ChatMarkdownBlock), findsOneWidget);
    expect(find.text('Projected'), findsNothing);
  });

  testWidgets('details examples in fenced code remain code', (tester) async {
    await tester.pumpWidget(host('```html\n<details>\n<summary>Example</summary>\n</details>\n```'));
    expect(find.text('html'), findsOneWidget);
    expect(find.text('Example'), findsNothing);
  });

  testWidgets('ordinary Markdown remains rendered', (tester) async {
    await tester.pumpWidget(host('Hello **world**'));
    expect(find.textContaining('Hello'), findsOneWidget);
    expect(find.byType(ExpansionTile), findsNothing);
  });
}
