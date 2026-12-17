import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/browser/webview_render_guard.dart';
import 'package:hermes_android/core/services/generated_media_service.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/core/widgets/artifact_viewer/artifact_html_policy.dart';
import 'package:hermes_android/core/widgets/attachment_card.dart';
import 'package:hermes_android/core/widgets/chat/embeds/html_preview_frame.dart';
import 'package:hermes_android/core/widgets/chat/embeds/embed_consent_store.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'support/fake_webview_platform.dart';

const _page = '<!doctype html><link rel="preconnect" href="https://example.com">'
    '<button data-hermes-send="Explain this">More</button>';
const _scope = 'html-card-test';
const _liveKey = ValueKey('inline-html-card-webview');

GeneratedMediaReference _reference(String directive) => GeneratedMediaService
    .parseSegments(directive)
    .whereType<GeneratedMediaFileSegment>()
    .single
    .reference;

void main() {
  late Directory directory;
  late FakeWebViewPlatform web;
  late File file;
  late int downloads;
  late int opens;
  late ScrollController scroll;
  final directive = _reference('::preview{file="/workspace/card.html" height="160"}');
  final attachment = _reference('MEDIA:/workspace/card.html');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await EmbedConsentStore.load();
    web = _DialogPlatform();
    WebViewPlatform.instance = web;
    directory = Directory.systemTemp.createTempSync('up150-html-card-');
    GeneratedMediaService.cacheRootForTesting = directory;
    file = await GeneratedMediaService.ensureDownloaded(
      _scope, directive, baseDir: directory,
      fetchServerPath: (_) async => Uint8List.fromList(utf8.encode(_page)),
    );
    downloads = 0;
    opens = 0;
    scroll = ScrollController();
  });

  tearDown(() {
    scroll.dispose();
    GeneratedMediaService.cacheRootForTesting = null;
    EmbedConsentStore.debugUse(null);
    directory.deleteSync(recursive: true);
  });

  Widget host(GeneratedMediaReference reference, {bool below = false}) => MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: Strings.localizationsDelegates,
    supportedLocales: Strings.supportedLocales,
    theme: AppTheme.hermesRedDark,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: true),
      child: child!,
    ),
    home: Scaffold(
      body: SingleChildScrollView(
        controller: scroll,
        child: Column(children: [
          if (below) const SizedBox(height: 750),
          GeneratedMediaAttachmentCard(
            reference: reference,
            readyMemoKey: _scope,
            autoLoad: true,
            onOpen: (_, _, _, _, _, _) async { opens++; },
            load: (_, _) async { downloads++; return file; },
          ),
          const SizedBox(height: 800),
        ]),
      ),
    ),
  );

  testWidgets('directive runs only onscreen and blocks unsolicited requests', (tester) async {
    await tester.pumpWidget(host(directive, below: true));
    await tester.pumpAndSettle();
    expect(web.controllers, isEmpty);
    scroll.jumpTo(720);
    await tester.pumpAndSettle();
    final live = find.byKey(_liveKey);
    expect(live, findsOneWidget);
    expect(tester.getSize(live).height, 160);
    final first = web.last;
    expect(first.loadedHtml.single, '<!doctype html><html></html>');
    final document = await _finish(tester, first);
    expect(document, contains("connect-src 'none'"));
    expect(document, contains('RTCPeerConnection'));
    expect(document, contains('<hermes-inert-link'));
    expect(document, isNot(contains('<link rel="preconnect"')));
    expect(first.loadedRequests, isEmpty);
    expect(first.loadedFiles, isEmpty);
    final delegate = first.navigationDelegate!;
    expect(await delegate.request('https://example.com/unsolicited'), NavigationDecision.prevent);
    expect(find.text('Open this link?'), findsNothing);
    expect(find.byType(AnimatedSize), findsNothing);
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(live, findsNothing);
    expect(first.loadedHtml, hasLength(2)); // Guest document was unloaded.
    expect(downloads, 0);
    scroll.jumpTo(720);
    await tester.pumpAndSettle();
    expect(live, findsOneWidget);
    expect(web.last, isNot(same(first)));
    await _finish(tester, web.last);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('MEDIA HTML keeps its automatic thumbnail independently of cards', (
    tester,
  ) async {
    await EmbedConsentStore.shared.setAutoShowCards(false);
    await tester.pumpWidget(host(attachment));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('inline-web-preview')), findsOneWidget);
    expect(find.byKey(_liveKey), findsNothing);
    expect(find.byType(HtmlPreviewFrame), findsNothing);
    expect(find.text('Open'), findsOneWidget);
    expect(opens, 0);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(opens, 1);
    expect(downloads, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('disabled cards require a named accessible Run preview action', (tester) async {
    await EmbedConsentStore.shared.setAutoShowCards(false);
    final semantics = tester.ensureSemantics();
    try {
      await tester.pumpWidget(host(directive));
      await tester.pumpAndSettle();
      expect(web.controllers, isEmpty);
      expect(find.bySemanticsLabel('Run preview'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('inline-html-card-run')));
      await tester.pumpAndSettle();
      expect(find.byKey(_liveKey), findsOneWidget);
      await _finish(tester, web.last);
      await tester.pumpWidget(const SizedBox());
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('only a trusted clicked link can launch, after native confirmation', (tester) async {
    final previous = UrlLauncherPlatform.instance;
    final launcher = FakeUrlLauncher();
    UrlLauncherPlatform.instance = launcher;
    addTearDown(() => UrlLauncherPlatform.instance = previous);
    await tester.pumpWidget(host(directive));
    await tester.pumpAndSettle();
    final controller = web.last;
    final document = await _finish(tester, controller);
    final prefix = RegExp(r'const prefix = "([^"]+)"').firstMatch(document)![1]!;
    final receive = controller.channelHandlers[ArtifactHtmlLinkBridge.channelName]!;
    const url = 'https://example.com/docs';
    receive(const JavaScriptMessage(message: 'forged:$url'));
    await tester.pumpAndSettle();
    expect(find.text('Open this link?'), findsNothing);
    expect(launcher.launches, isEmpty);

    receive(JavaScriptMessage(message: '$prefix$url'));
    await tester.pumpAndSettle();
    expect(find.text('Open this link?'), findsOneWidget);
    expect(launcher.launches, isEmpty);
    await tester.tap(find.text('Open', skipOffstage: true).last);
    await tester.pumpAndSettle();
    expect(launcher.launches, [(url, PreferredLaunchMode.externalApplication)]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('dialogs are silent and renderer failure can be retried', (tester) async {
    final watch = _RendererWatch();
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      theme: AppTheme.hermesRedDark,
      home: Scaffold(
        body: HtmlPreviewFrame(file: file, autoShow: true, rendererWatch: watch),
      ),
    ));
    await tester.pumpAndSettle();
    final first = web.last as _DialogController;
    expect(first.dialogsInstalledBeforeLoad, isTrue);
    await _finish(tester, first);
    const message = 'Guest message';
    await first.alert!(const JavaScriptAlertDialogRequest(message: message, url: 'about:blank'));
    expect(await first.confirm!(const JavaScriptConfirmDialogRequest(message: message, url: 'about:blank')), isFalse);
    expect(await first.prompt!(const JavaScriptTextInputDialogRequest(
      message: message, url: 'about:blank', defaultText: 'Untrusted',
    )), isEmpty);
    expect(find.text(message), findsNothing);
    final crash = watch.watched.values.single;
    crash();
    await tester.pumpAndSettle();
    expect(find.byKey(_liveKey), findsNothing);
    expect(watch.watched, isEmpty);
    await tester.tap(find.byKey(const ValueKey('web-page-retry')));
    await tester.pumpAndSettle();
    expect(web.last, isNot(same(first)));
    await _finish(tester, web.last);
    crash();
    await tester.pumpAndSettle();
    expect(find.byKey(_liveKey), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect(watch.watched, isEmpty);
  });

  for (final talkBack in [false, true]) {
    testWidgets('card prompt is a draft only (TalkBack: $talkBack)', (tester) async {
      final drafts = <String>[];
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: Strings.localizationsDelegates,
        supportedLocales: Strings.supportedLocales,
        theme: AppTheme.hermesRedDark,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(accessibleNavigation: talkBack),
          child: child!,
        ),
        home: Scaffold(
          body: HtmlPreviewFrame(
            file: file,
            autoShow: true,
            onDraft: (text) async { drafts.add(text); return true; },
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final controller = web.last;
      await _finish(tester, controller);
      final script = controller.javaScriptCalls.single;
      final token = RegExp(r'\}\)\s*\("([^"]+)"').firstMatch(script)![1]!;
      final receive = controller.channelHandlers['HermesPreview']!;
      receive(JavaScriptMessage(message: '$token:1:No native tap'));
      await tester.pump();
      expect(drafts, isEmpty);
      expect(controller.javaScriptCalls.last, contains('undelivered'));
      await tester.tapAt(tester.getCenter(find.byKey(_liveKey)));
      receive(const JavaScriptMessage(message: 'forged:1:No authenticated click'));
      expect(drafts, isEmpty);
      receive(JavaScriptMessage(message: '$token:2:  Explain this  '));
      await tester.pump();
      expect(drafts, talkBack ? isEmpty : ['Explain this']);
      expect(controller.javaScriptCalls.last, contains(talkBack ? 'undelivered' : '"draft":true'));
      receive(JavaScriptMessage(message: '$token:3:One tap cannot do it again'));
      await tester.pump();
      expect(drafts, talkBack ? isEmpty : ['Explain this']);
      expect(controller.javaScriptCalls.last, contains('undelivered'));
      await tester.pumpWidget(const SizedBox());
    });
  }
}

Future<String> _finish(WidgetTester tester, FakeWebViewController web) async {
  web.navigationDelegate!.load('about:blank');
  await tester.pumpAndSettle();
  final call = web.javaScriptCalls.single;
  const marker = '  document.write(';
  final start = call.indexOf(marker) + marker.length;
  final end = call.indexOf(');\n  finish();', start);
  return jsonDecode(call.substring(start, end)) as String;
}

class _DialogPlatform extends FakeWebViewPlatform {
  @override
  FakeWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) {
    final controller = _DialogController(params);
    controllers.add(controller);
    return controller;
  }
}

class _DialogController extends FakeWebViewController {
  _DialogController(super.params);

  Future<void> Function(JavaScriptAlertDialogRequest)? alert;
  Future<bool> Function(JavaScriptConfirmDialogRequest)? confirm;
  Future<String> Function(JavaScriptTextInputDialogRequest)? prompt;
  bool dialogsInstalledBeforeLoad = false;

  @override
  Future<void> setOnJavaScriptAlertDialog(
    Future<void> Function(JavaScriptAlertDialogRequest) callback,
  ) async => alert = callback;

  @override
  Future<void> setOnJavaScriptConfirmDialog(
    Future<bool> Function(JavaScriptConfirmDialogRequest) callback,
  ) async => confirm = callback;

  @override
  Future<void> setOnJavaScriptTextInputDialog(
    Future<String> Function(JavaScriptTextInputDialogRequest) callback,
  ) async => prompt = callback;

  @override
  Future<void> loadHtmlString(String html, {String? baseUrl}) {
    if (loadedHtml.isEmpty) {
      dialogsInstalledBeforeLoad = alert != null && confirm != null && prompt != null;
    }
    return super.loadHtmlString(html, baseUrl: baseUrl);
  }
}

class _RendererWatch implements WebViewRendererWatch {
  final watched = <WebViewController, VoidCallback>{};

  @override
  Future<void> watch(WebViewController controller, VoidCallback onGone) async {
    watched[controller] = onGone;
  }

  @override
  void forget(WebViewController controller) => watched.remove(controller);
}
