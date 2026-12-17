import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/session.dart';
import 'package:hermes_android/core/screens/chat_screen.dart';
import 'package:hermes_android/core/services/active_chat_service.dart';
import 'package:hermes_android/core/services/app_lock.dart';
import 'package:hermes_android/core/services/approval_policy.dart';
import 'package:hermes_android/core/services/font_size_service.dart';
import 'package:hermes_android/core/services/generated_media_service.dart';
import 'package:hermes_android/core/services/notifications/notification_service.dart';
import 'package:hermes_android/core/services/secure_storage.dart';
import 'package:hermes_android/core/services/sftp_transfer_service.dart';
import 'package:hermes_android/core/services/ssh_manager.dart';
import 'package:hermes_android/core/services/ssh_session_service.dart';
import 'package:hermes_android/core/widgets/chat/embeds/embed_consent_store.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/main.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'support/fake_webview_platform.dart';
import 'support/nav_harness.dart';
import 'support/test_api_client.dart';

void main() {
  testWidgets('a card drafts text in its chat and confirms before replacing it', (tester) async {
    navView(tester, size: const Size(412, 915));
    final directory = Directory.systemTemp.createTempSync('up150-html-chat-');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    messenger.setMockMethodCallHandler(pathProvider, (_) async => directory.path);
    addTearDown(() {
      messenger.setMockMethodCallHandler(pathProvider, null);
      EmbedConsentStore.debugUse(null);
      GeneratedMediaService.cacheRootForTesting = null;
      directory.deleteSync(recursive: true);
    });
    final web = FakeWebViewPlatform();
    WebViewPlatform.instance = web;
    final conn = navConnection();
    final manager = await navManager({'onboarding_done': true});
    final prefs = await SharedPreferences.getInstance();
    await EmbedConsentStore.load(prefs);
    const directive = '::preview{file="/workspace/card.html" height="160"}';
    final reference = GeneratedMediaService.parseSegments(directive)
        .whereType<GeneratedMediaFileSegment>().single.reference;
    GeneratedMediaService.cacheRootForTesting = directory;
    await tester.runAsync(() => GeneratedMediaService.ensureDownloaded(
      '${conn.id}\u0000default', reference, baseDir: directory,
      fetchServerPath: (_) async => Uint8List.fromList(utf8.encode('<p>Card</p>')),
    ));
    final session = Session(
      id: 'html-chat', title: 'HTML QA', model: 'test', source: 'mobile',
      messageCount: 2, isActive: true, preview: '', startedAt: 0,
    );
    final activeChats = ActiveChatService(attachDesktopRuntimeOnLoad: false);
    addTearDown(activeChats.dispose);
    final chat = activeChats.attach(
      connection: conn, sessionId: session.id, logicalSessionId: session.logicalId,
      sessionTitle: session.displayTitle, sessionProfile: session.profile,
      api: testApiClient(
        baseUrl: 'http://127.0.0.1:8642',
        httpClient: MockClient((_) async => http.Response('not found', 404)),
      ),
    );
    chat.internalMessagesForTesting = [
      {'role': 'user', 'content': 'Make a card'},
      {'role': 'assistant', 'content': directive},
    ];
    chat.messagesLoaded = true;
    final secure = SecureStorage();
    final ssh = SshManager(secure, manager);
    final notifications = NotificationService(prefs);
    await tester.pumpWidget(HermesApp(
      connManager: manager, appLock: AppLockService(prefs),
      approvalPolicy: ApprovalPolicyService(prefs), fontSize: FontSizeService(prefs),
      sshManager: ssh, sftpTransfers: SftpTransferService(ssh, notifications),
      sshSessions: SshSessionService(ssh), notifications: notifications,
      activeChats: activeChats,
    ));
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 400));
    var sends = 0;
    Navigator.of(tester.element(find.byType(Navigator).first)).push(
      MaterialPageRoute<void>(builder: (_) => ChatScreen(
        connection: conn, session: session, sendAttemptObserver: () => sends++,
      )),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    final composer = find.descendant(
      of: find.byKey(const ValueKey('composer-field-slot')),
      matching: find.byType(TextField),
    );
    final live = find.byKey(const ValueKey('inline-html-card-webview'));
    expect(live, findsOneWidget);
    final strings = Strings.of(tester.element(find.byType(ChatScreen)));
    String draftText() => tester.widget<TextField>(composer).controller!.text;
    Future<void> post(String prompt, int call) async {
      final controller = web.last;
      if (controller.javaScriptCalls.isEmpty) {
        controller.navigationDelegate!.load('about:blank');
        await tester.pump();
      }
      final token = RegExp(r'\}\)\s*\("([^"]+)"')
          .firstMatch(controller.javaScriptCalls.first)![1]!;
      await tester.tapAt(tester.getCenter(live));
      controller.channelHandlers['HermesPreview']!(
        JavaScriptMessage(message: '$token:$call:$prompt'),
      );
      await tester.pump();
    }

    await post('Explain this card', 1);
    expect(draftText(), 'Explain this card');
    expect(sends, 0);
    expect(chat.messages, hasLength(2));
    // The bridge rate limit uses a monotonic wall clock, not frame time.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1050)));
    await post('Not this one', 2);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(strings.htmlPreviewDraftTitle), findsOneWidget);
    expect(draftText(), 'Explain this card');
    await tester.tap(find.text(strings.commonCancel).last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(draftText(), 'Explain this card');
    expect(find.text(strings.htmlPreviewDraftTitle), findsNothing);

    await post('Replace the draft', 1);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(strings.htmlPreviewDraftTitle), findsOneWidget);
    expect(draftText(), 'Explain this card');
    await tester.tap(find.text(strings.htmlPreviewUseDraft));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(draftText(), 'Replace the draft');
    expect(sends, 0);
    expect(chat.messages, hasLength(2));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
