import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/browser/webview_render_guard.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/core/widgets/artifact_viewer/artifact_viewer_screen.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
import 'package:webview_flutter/webview_flutter.dart' show WebViewController;
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import 'support/fake_webview_platform.dart';

const _page =
    '<p>Example</p><script>window.open("https://example.com");</script>';
const _webView = ValueKey('artifact-viewer-webview');
const _retry = ValueKey('web-page-retry');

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
    dialogsInstalledBeforeLoad =
        alert != null && confirm != null && prompt != null;
    return super.loadHtmlString(html, baseUrl: baseUrl);
  }
}

class _DialogPlatform extends FakeWebViewPlatform {
  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) {
    final controller = _DialogController(params);
    controllers.add(controller);
    return controller;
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

Future<void> _open(
  WidgetTester tester, {
  bool svg = false,
  WebViewRendererWatch? rendererWatch,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.fromMode(AppThemeMode.dark),
      locale: const Locale('en'),
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      home: ArtifactViewerScreen(
        name: svg ? 'image.svg' : 'page.html',
        mimeType: svg ? 'image/svg+xml' : 'text/html',
        loadBytes: () async => Uint8List.fromList(
          utf8.encode(svg ? '<svg xmlns="http://www.w3.org/2000/svg"/>' : _page),
        ),
        webViewSettingsFor: (_) => null,
        rendererWatch: rendererWatch,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  late _DialogPlatform web;
  late FakeUrlLauncher launcher;
  late UrlLauncherPlatform previousLauncher;

  setUp(() {
    web = _DialogPlatform();
    WebViewPlatform.instance = web;
    previousLauncher = UrlLauncherPlatform.instance;
    launcher = FakeUrlLauncher();
    UrlLauncherPlatform.instance = launcher;
  });
  tearDown(() => UrlLauncherPlatform.instance = previousLauncher);

  testWidgets('a failed main-frame render offers a fresh WebView on retry', (
    tester,
  ) async {
    await _open(tester);
    final first = web.last;
    first.navigationDelegate!.fail('about:blank');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(_webView), findsNothing);
    expect(find.byKey(_retry), findsOneWidget);

    await tester.tap(find.byKey(_retry));
    await tester.pumpAndSettle();
    expect(web.last, isNot(same(first)));
    expect(web.last.loadedHtml.single, contains(_page));
    expect(find.byKey(_webView), findsOneWidget);
    expect(find.byKey(_retry), findsNothing);
  });

  testWidgets('a dead renderer is discarded and its callbacks are ignored', (
    tester,
  ) async {
    final watch = _RendererWatch();
    await _open(tester, rendererWatch: watch);
    final crashed = watch.watched.keys.single;
    final reportCrash = watch.watched.values.single;
    expect(crashed.platform, same(web.last));
    reportCrash();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(_webView), findsNothing);
    expect(watch.watched, isEmpty);

    await tester.tap(find.byKey(_retry));
    await tester.pumpAndSettle();
    expect(watch.watched.keys.single, isNot(same(crashed)));
    expect(watch.watched.keys.single.platform, same(web.last));
    reportCrash();
    await tester.pumpAndSettle();
    expect(find.byKey(_webView), findsOneWidget);
    expect(find.byKey(_retry), findsNothing);

    await tester.pumpWidget(const SizedBox());
    expect(watch.watched, isEmpty);
  });

  testWidgets('JavaScript dialogs are handled silently before scripts run', (
    tester,
  ) async {
    await _open(tester);
    final controller = web.last as _DialogController;
    expect(controller.dialogsInstalledBeforeLoad, isTrue);
    const message = 'Untrusted dialog';
    await controller.alert!(
      const JavaScriptAlertDialogRequest(message: message, url: 'about:blank'),
    );
    expect(
      await controller.confirm!(
        const JavaScriptConfirmDialogRequest(message: message, url: 'about:blank'),
      ),
      isFalse,
    );
    expect(
      await controller.prompt!(
        const JavaScriptTextInputDialogRequest(
          message: message,
          url: 'about:blank',
          defaultText: 'untrusted default',
        ),
      ),
      isEmpty,
    );
    await tester.pumpAndSettle();
    expect(find.text(message), findsNothing);
    expect(find.byKey(_webView), findsOneWidget);
  });

  testWidgets('neither unsolicited requests nor a drag can authorize a link', (
    tester,
  ) async {
    await _open(tester);
    final controller = web.last;
    final delegate = controller.navigationDelegate!;
    const url = 'https://example.com/popup';
    expect(await delegate.request(url), NavigationDecision.prevent);
    expect(
      await delegate.request(url, mainFrame: false),
      NavigationDecision.prevent,
    );
    final document = controller.loadedHtml.single;
    expect(document, contains('value:function(){return null;}'));
    expect(
      document.indexOf('Object.defineProperty(window,"open"'),
      lessThan(document.indexOf(_page)),
    );

    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(_webView)),
    );
    const travel = Offset(80, 0);
    await gesture.moveBy(travel);
    await gesture.moveBy(-travel);
    await gesture.up();
    expect(await delegate.request(url), NavigationDecision.prevent);
    await tester.pumpAndSettle();
    expect(launcher.launches, isEmpty);
    expect(find.text('Open this link?'), findsNothing);
    expect(controller.loadedHtml, [document]);
    expect(controller.loadedRequests, isEmpty);
  });

  testWidgets('a non-link tap does not authorize a navigation prompt', (
    tester,
  ) async {
    await _open(tester);
    final controller = web.last;
    await tester.tapAt(tester.getCenter(find.byKey(_webView)));
    expect(
      await controller.navigationDelegate!.request('https://example.com/docs'),
      NavigationDecision.prevent,
    );
    await tester.pumpAndSettle();
    expect(find.text('Open this link?'), findsNothing);
    expect(launcher.launches, isEmpty);
    expect(controller.loadedHtml, hasLength(1));
    expect(controller.loadedRequests, isEmpty);
  });

  testWidgets('SVG still opens a tapped web link without HTML confirmation', (
    tester,
  ) async {
    await _open(tester, svg: true);
    final controller = web.last as _DialogController;
    expect(controller.javaScriptMode, JavaScriptMode.disabled);
    expect(controller.dialogsInstalledBeforeLoad, isFalse);
    await tester.tapAt(tester.getCenter(find.byKey(_webView)));
    const url = 'https://example.com/svg';
    expect(
      await controller.navigationDelegate!.request(url),
      NavigationDecision.prevent,
    );
    await tester.pumpAndSettle();
    expect(launcher.launches, [(url, PreferredLaunchMode.externalApplication)]);
    expect(find.text('Open this link?'), findsNothing);
  });
}
