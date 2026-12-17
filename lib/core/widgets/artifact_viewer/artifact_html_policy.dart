import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

/// Security policy of the in-app HTML/SVG artifact viewer.
///
/// Guest documents come from the agent and are untrusted. The viewer loads
/// exactly one document with [WebViewController.loadHtmlString] and then:
///
/// * blocks every main-frame navigation (meta refresh, `location.href`,
///   `window.open`, `target=_blank`, form posts) — the WebView never leaves
///   the initial document;
/// * offers to open an `http(s)` URL only when the main-frame request matches
///   the href reported by the trusted HTML click listener; other requests are
///   dropped silently. The script-disabled SVG viewer keeps its tap behavior;
/// * never launches non-web schemes (`file:`, `intent:`, `javascript:`,
///   `data:`, `content:` …);
/// * wraps the document in a Content-Security-Policy that denies every
///   network, frame, object and form destination (only inline styles and
///   `data:` media resources render) and, with scripts on, pins
///   `window.open` to a no-op.
///
/// Inline JavaScript runs by default, with the same trust model as Desktop's
/// `<iframe sandbox="allow-scripts">` (no same-origin): the WebView has only
/// an authenticated link-click channel, disables file/content access, cannot
/// fetch anything (CSP), cannot navigate, cannot open windows or launch `intent:` or
/// any other non-web scheme. A script can at most redraw its own document, so
/// asking the user to opt in only added friction without adding protection.
/// JavaScript is still disabled while the WebView is configured and for SVG.
class ArtifactHtmlNavigationPolicy {
  ArtifactHtmlNavigationPolicy({
    Future<bool> Function(Uri uri)? launchExternal,
    this.confirmExternal,
    DateTime Function()? clock,
    this.tapWindow = const Duration(milliseconds: 1200),
  }) : _launchExternal = launchExternal ?? launchArtifactLinkExternally,
       _clock = clock ?? DateTime.now;

  final Future<bool> Function(Uri uri) _launchExternal;
  final DateTime Function() _clock;

  /// How long a click report can authorize a matching navigation request.
  final Duration tapWindow;

  /// When set, even a tapped web link must be approved before leaving the app.
  final Future<bool> Function(Uri uri)? confirmExternal;

  ({DateTime at, Uri? href})? _lastTap;
  bool _confirming = false;

  void registerLinkClick(String href) {
    clearUserTap();
    final uri = Uri.tryParse(href);
    if (!_confirming && uri != null && isExternalWebLink(uri)) {
      _lastTap = (at: _clock(), href: uri);
    }
  }

  /// Retains pointer-based authorization for callers outside the HTML
  /// artifact viewer, including its script-disabled SVG image path.
  void registerUserTap() {
    if (!_confirming) _lastTap = (at: _clock(), href: null);
  }

  void clearUserTap() => _lastTap = null;

  bool _consumeTap(Uri? uri) {
    final tap = _lastTap;
    clearUserTap();
    if (tap == null || (tap.href != null && tap.href != uri)) return false;
    final elapsed = _clock().difference(tap.at);
    return !elapsed.isNegative && elapsed <= tapWindow;
  }

  /// Navigation-delegate callback. Always prevents the navigation; the only
  /// possible side effect is opening a tapped web link externally.
  NavigationDecision onNavigationRequest(NavigationRequest request) {
    // Any main-frame request consumes the click, matched or not.
    final uri = Uri.tryParse(request.url);
    final userTap = request.isMainFrame && _consumeTap(uri);
    if (userTap && !_confirming && uri != null && isExternalWebLink(uri)) {
      unawaited(_launch(uri));
    }
    return NavigationDecision.prevent;
  }

  Future<void> _launch(Uri uri) async {
    try {
      final confirm = confirmExternal;
      if (confirm != null) {
        _confirming = true;
        try {
          if (!await confirm(uri)) return;
        } finally {
          _confirming = false;
          clearUserTap();
        }
      }
      await _launchExternal(uri);
    } catch (error) {
      debugPrint(
        'Artifact viewer: external link failed '
        '(${uri.scheme}://${uri.host}): ${error.runtimeType}',
      );
    }
  }

  /// Only absolute `http`/`https` URLs with a host ever leave the app.
  static bool isExternalWebLink(Uri uri) =>
      (uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isNotEmpty;
}

/// Default external opener: the system browser, never an in-app tab.
Future<bool> launchArtifactLinkExternally(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);

/// CSP for a guest document. Nothing may be fetched from the network, no
/// frame/object can be embedded and forms cannot submit anywhere.
String artifactContentSecurityPolicy({required bool scriptsEnabled}) => [
  "default-src 'none'",
  scriptsEnabled ? "script-src 'unsafe-inline'" : "script-src 'none'",
  "style-src 'unsafe-inline' data:",
  'img-src data: blob:',
  'media-src data: blob:',
  'font-src data:',
  "connect-src 'none'",
  "frame-src 'none'",
  "child-src 'none'",
  "worker-src 'none'",
  "object-src 'none'",
  "form-action 'none'",
  "base-uri 'none'",
].join('; ');

// Writable and enumerable on purpose: a guest script that declares its own
// top-level `function open(…)` (a dialog helper, say) must still load. On a
// non-writable, non-configurable global the engine refuses the declaration
// («Identifier 'open' has already been declared») and the whole script, and
// with it a page drawn by script, never runs. The native `window.open` is
// gone either way: the page can only put its own function there.
const String _windowOpenLock =
    '<script>(function(){try{Object.defineProperty(window,"open",'
    '{value:function(){return null;},writable:true,enumerable:true,'
    'configurable:false});}catch(e){}})();</script>';

/// Authenticates click reports: guest scripts can call the channel directly,
/// so the listener keeps a per-document secret outside the guest DOM.
final class ArtifactHtmlLinkBridge {
  static const channelName = 'ArtifactLinkClick';

  String? _prefix;

  String? reportedHref(String message) {
    final prefix = _prefix;
    if (prefix == null || !message.startsWith(prefix)) return null;
    return message.substring(prefix.length);
  }

  String _newDocumentListener({required bool interceptLinks}) {
    final random = Random.secure();
    final nonce = base64UrlEncode(List.generate(16, (_) => random.nextInt(256)));
    final prefix = '$nonce:';
    _prefix = prefix;
    // Install first, remove the script carrying the secret, and capture the
    // native APIs before guest code can replace them. The composed path finds
    // the anchor even when the click target is a child of the link.
    return '''<script>(function(){
      document.currentScript.remove();
      const send = $channelName.postMessage.bind($channelName);
      const prefix = ${jsonEncode(prefix)};
      const call = Function.prototype.call.bind(Function.prototype.call);
      const path = Event.prototype.composedPath;
      const preventDefault = Event.prototype.preventDefault;
      const href = Object.getOwnPropertyDescriptor(HTMLAnchorElement.prototype, 'href').get;
      window.addEventListener('click', function(event){
        if (!event.isTrusted${interceptLinks ? ' || event.defaultPrevented' : ''}) return;
        const nodes = call(path, event);
        for (let i = 0; i < nodes.length; i++) {
          let url;
          try { url = call(href, nodes[i]); } catch (_) { continue; }
          ${interceptLinks ? 'call(preventDefault, event);' : ''}
          send(prefix + url);
          return;
        }
        send(prefix);
      }, true);
    })();</script>''';
  }
}

final RegExp _leadingDoctype = RegExp(
  r'^\s*<!doctype[^>]*>',
  caseSensitive: false,
);

/// Wraps [html] with the guard CSP and, when scripts are enabled, installs the
/// window lock and optional click listener before any guest scripts run.
/// A leading `<!doctype>` stays first so standards mode survives.
String buildGuardedArtifactHtml(
  String html, {
  required bool scriptsEnabled,
  ArtifactHtmlLinkBridge? linkBridge,
  bool interceptLinks = false,
  String trustedPrelude = '',
}) {
  final csp = artifactContentSecurityPolicy(scriptsEnabled: scriptsEnabled);
  final guard =
      '<meta http-equiv="Content-Security-Policy" content="$csp">'
      '${scriptsEnabled ? _windowOpenLock : ''}'
      '${scriptsEnabled ? linkBridge?._newDocumentListener(interceptLinks: interceptLinks) ?? '' : ''}'
      '$trustedPrelude';
  final doctype = _leadingDoctype.firstMatch(html);
  if (doctype == null) return '$guard$html';
  return '${doctype.group(0)}$guard${html.substring(doctype.end)}';
}

/// An SVG is never loaded as a document: it is embedded as an `<img>` data
/// URI, where SVG scripts and external references cannot run or load.
String buildGuardedSvgHtml(String svg) {
  final data = base64Encode(utf8.encode(svg));
  return buildGuardedArtifactHtml(
    '<!doctype html><html><head><meta name="viewport" '
    'content="width=device-width, initial-scale=1"><style>html,body{margin:0;'
    'height:100%;background:#fff}body{display:flex;align-items:center;'
    'justify-content:center}img{max-width:100%;max-height:100%}</style>'
    '</head><body><img alt="" src="data:image/svg+xml;base64,$data">'
    '</body></html>',
    scriptsEnabled: false,
  );
}

/// Platform-level WebView settings the viewer locks down before loading.
/// Abstracted so tests can prove the exact configuration without a device.
abstract interface class ArtifactWebViewPlatformSettings {
  Future<void> setAllowFileAccess(bool allow);
  Future<void> setAllowContentAccess(bool allow);
  Future<void> setGeolocationEnabled(bool enabled);
  Future<void> denyGeolocationPrompts();
  Future<void> setMixedContentNeverAllow();
  Future<void> setMediaPlaybackRequiresUserGesture(bool require);
  Future<void> refuseFileChooser();
}

typedef ArtifactWebViewSettingsFactory =
    ArtifactWebViewPlatformSettings? Function(WebViewController controller);

/// Android implementation backed by [AndroidWebViewController].
ArtifactWebViewPlatformSettings? defaultArtifactWebViewSettings(
  WebViewController controller,
) {
  final platform = controller.platform;
  if (platform is AndroidWebViewController) {
    return _AndroidArtifactWebViewSettings(platform);
  }
  return null;
}

final class _AndroidArtifactWebViewSettings
    implements ArtifactWebViewPlatformSettings {
  const _AndroidArtifactWebViewSettings(this._controller);

  final AndroidWebViewController _controller;

  @override
  Future<void> setAllowFileAccess(bool allow) =>
      _controller.setAllowFileAccess(allow);

  @override
  Future<void> setAllowContentAccess(bool allow) =>
      _controller.setAllowContentAccess(allow);

  @override
  Future<void> setGeolocationEnabled(bool enabled) =>
      _controller.setGeolocationEnabled(enabled);

  @override
  Future<void> denyGeolocationPrompts() =>
      _controller.setGeolocationPermissionsPromptCallbacks(
        onShowPrompt: (_) async =>
            const GeolocationPermissionsResponse(allow: false, retain: false),
      );

  @override
  Future<void> setMixedContentNeverAllow() =>
      _controller.setMixedContentMode(MixedContentMode.neverAllow);

  @override
  Future<void> setMediaPlaybackRequiresUserGesture(bool require) =>
      _controller.setMediaPlaybackRequiresUserGesture(require);

  @override
  Future<void> refuseFileChooser() =>
      _controller.setOnShowFileSelector((_) async => const <String>[]);
}

/// Applies the full lock-down to [controller] and wires [policy] as its only
/// navigation delegate. Must complete before any content is loaded. A page
/// loaded from the network can hear when it finished ([onPageFinished]) or
/// failed ([onWebResourceError]).
Future<void> configureArtifactWebView(
  WebViewController controller, {
  required ArtifactHtmlNavigationPolicy policy,
  ArtifactWebViewSettingsFactory settingsFor = defaultArtifactWebViewSettings,
  void Function(String url)? onPageFinished,
  void Function(WebResourceError error)? onWebResourceError,
}) async {
  await controller.setJavaScriptMode(JavaScriptMode.disabled);
  await controller.setNavigationDelegate(
    NavigationDelegate(
      onNavigationRequest: policy.onNavigationRequest,
      onPageFinished: onPageFinished,
      onWebResourceError: onWebResourceError,
    ),
  );
  await controller.enableZoom(true);
  final settings = settingsFor(controller);
  if (settings != null) {
    await settings.setAllowFileAccess(false);
    await settings.setAllowContentAccess(false);
    await settings.setGeolocationEnabled(false);
    await settings.denyGeolocationPrompts();
    await settings.setMixedContentNeverAllow();
    await settings.setMediaPlaybackRequiresUserGesture(true);
    await settings.refuseFileChooser();
  }
}

/// Answers guest dialogs without showing untrusted text in a native prompt.
Future<void> silenceArtifactHtmlDialogs(WebViewController controller) async {
  try {
    await controller.setOnJavaScriptAlertDialog((_) async {});
    await controller.setOnJavaScriptConfirmDialog((_) async => false);
    await controller.setOnJavaScriptTextInputDialog((_) async => '');
  } on UnimplementedError {
    // Platform implementations without dialog hooks (e.g. test WebViews).
    // Both shipped WebView implementations support these hooks.
    if (controller.platform is AndroidWebViewController) rethrow;
  }
}

/// Camera/microphone/MIDI requests from guest content are always denied.
void denyArtifactPermissionRequest(WebViewPermissionRequest request) =>
    unawaited(request.deny());
