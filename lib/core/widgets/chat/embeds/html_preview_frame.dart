import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../browser/webview_render_guard.dart';
import '../../../services/html_preview_intent.dart';
import '../../artifact_viewer/artifact_html_policy.dart';
import '../../artifact_viewer/web_preview.dart';
import '../../hermes_premium_ui.dart' show showHermesConfirmDialog;

// Ported from upstream's inline HTML policy. The CSP alone does not govern
// WebRTC or connection hints. These document guards are defense in depth,
// not a claim that the embedded browser is a native network sandbox.
const _networkGuard = '''
<meta http-equiv="Content-Security-Policy" content="webrtc 'block'">
<meta http-equiv="x-dns-prefetch-control" content="off">
<script>(function(){
  var w=window,d=document;
  function lock(o,k,v){try{Object.defineProperty(o,k,{value:v,
    writable:false,enumerable:false,configurable:false})}catch(e){}}
  ["RTCPeerConnection","webkitRTCPeerConnection","RTCDataChannel",
   "RTCSessionDescription","RTCIceCandidate","RTCRtpSender",
   "RTCRtpReceiver","RTCRtpTransceiver","RTCDtlsTransport","RTCIceTransport",
   "RTCSctpTransport","RTCCertificate","RTCEncodedAudioFrame",
   "RTCEncodedVideoFrame","RTCRtpScriptTransform","WebTransport"]
   .forEach(function(n){lock(w,n,void 0)});
  function nul(){return null}
  [w.HTMLIFrameElement,w.HTMLFrameElement,w.HTMLObjectElement,
   w.HTMLEmbedElement].forEach(function(C){if(!C)return;var p=C.prototype;
    ["contentWindow","contentDocument"].forEach(function(k){try{
      Object.defineProperty(p,k,{get:nul,enumerable:true,configurable:false});
    }catch(e){}});if("getSVGDocument" in p)lock(p,"getSVGDocument",nul);
  });
  var bad="link,iframe,frame,frameset,object,embed,portal,fencedframe";
  var matches=Function.call.bind(Element.prototype.matches);
  var remove=Function.call.bind(Element.prototype.remove);
  var select=Function.call.bind(Element.prototype.querySelectorAll);
  var options={childList:true,subtree:true};
  var observer=new MutationObserver(function(records){
    for(var i=0;i<records.length;i++){
      var nodes=records[i].addedNodes;
      for(var j=0;j<nodes.length;j++){
        var node=nodes[j];if(node.nodeType!==1)continue;
        if(matches(node,bad)){remove(node);continue;}
        var nested=select(node,bad);
        for(var k=0;k<nested.length;k++)remove(nested[k]);
      }
    }
  });
  var observe=observer.observe.bind(observer);
  observe(d,options);
  var attach=Function.call.bind(Element.prototype.attachShadow);
  lock(Element.prototype,"attachShadow",function(options){
    var root=attach(this,options);observe(root,{childList:true,subtree:true});return root;
  });
  lock(Element.prototype,"setHTMLUnsafe",void 0);
  if(w.ShadowRoot)lock(w.ShadowRoot.prototype,"setHTMLUnsafe",void 0);
})();</script>
''';

final _linkTag = RegExp(r'<link(?=[\s/>])', caseSensitive: false);
final _shadowRootAttr = RegExp(
  r'shadowroot(mode|delegatesfocus|clonable|serializable)?(?=\s*=)',
  caseSensitive: false,
);
final _metaRefresh = RegExp(
  r'''http-equiv\s*=\s*(["']?)\s*refresh\1''',
  caseSensitive: false,
);

const _reducedMotionCss = '<style>*,*::before,*::after{'
    'animation:none!important;transition:none!important;'
    'scroll-behavior:auto!important}</style>';
const _emptyDocument = '<!doctype html><html></html>';

/// The directive's live, isolated browser. Downloading and the file actions
/// remain with GeneratedMediaAttachmentCard, not with the guest page.
class HtmlPreviewFrame extends StatefulWidget {
  const HtmlPreviewFrame({
    super.key,
    required this.file,
    required this.autoShow,
    this.runRequested = false,
    this.height,
    this.onDraft,
    this.rendererWatch,
  });

  final File file;
  final bool autoShow;
  final bool runRequested;
  final double? height;
  final HtmlPreviewDraft? onDraft;
  final WebViewRendererWatch? rendererWatch;

  @override
  State<HtmlPreviewFrame> createState() => _HtmlPreviewFrameState();
}

class _HtmlPreviewFrameState extends State<HtmlPreviewFrame>
    with WidgetsBindingObserver {
  ScrollPosition? _position;
  WebViewController? _controller;
  HtmlPreviewIntent? _intent;
  Timer? _deadline;
  bool _scheduled = false;
  bool _manual = false;
  bool _loaded = false;
  bool _failed = false;
  bool _visible = false;
  bool _covered = false;
  bool _accessible = false;
  bool _reduceMotion = false;

  bool get _inForeground {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return lifecycle == null || lifecycle == AppLifecycleState.resumed;
  }

  bool get _allowed => widget.autoShow || widget.runRequested || _manual;
  bool get _scrolling => _position?.isScrollingNotifier.value ?? false;
  WebViewRendererWatch get _watch =>
      widget.rendererWatch ?? WebViewRenderGuard.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _covered = !TickerMode.valuesOf(context).enabled ||
        ModalRoute.isCurrentOf(context) == false;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (reduceMotion != _reduceMotion && _controller != null) _drop();
    _reduceMotion = reduceMotion;
    _accessible = MediaQuery.accessibleNavigationOf(context);
    if (_accessible) _intent?.clear();
    if (_covered) _drop();
    final position = Scrollable.maybeOf(context)?.position;
    if (!identical(_position, position)) {
      _position?.removeListener(_schedule);
      _position?.isScrollingNotifier.removeListener(_scrollChanged);
      _position = position;
      position?.addListener(_schedule);
      position?.isScrollingNotifier.addListener(_scrollChanged);
    }
    _schedule();
  }

  @override
  void didUpdateWidget(covariant HtmlPreviewFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.file.path != widget.file.path ||
        (oldWidget.onDraft == null) != (widget.onDraft == null)) {
      _drop();
      _failed = false;
      _manual = false;
    }
    if (!_allowed) {
      _drop();
      _failed = false;
    }
    _schedule();
  }

  void _scrollChanged() {
    if (_scrolling) _intent?.clear();
    _schedule();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      setState(_drop);
    } else {
      _schedule();
    }
  }

  void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted) return;
      _visible = _isOnscreen();
      if (!_visible || _covered || !_inForeground || !_allowed) {
        if (_controller != null) setState(_drop);
        return;
      }
      if (!_scrolling && !_failed && _controller == null) _start();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  bool _isOnscreen() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return false;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    final viewport = Scrollable.maybeOf(context)?.context.findRenderObject();
    final bounds = viewport is RenderBox && viewport.attached && viewport.hasSize
        ? viewport.localToGlobal(Offset.zero) & viewport.size
        : Offset.zero & MediaQuery.sizeOf(context);
    return rect.overlaps(bounds);
  }

  void _drop({bool clearDocument = true}) {
    _deadline?.cancel();
    _deadline = null;
    _intent?.dispose();
    _intent = null;
    final controller = _controller;
    _controller = null;
    _loaded = false;
    if (controller != null) {
      _watch.forget(controller);
      // Unloading stops guest scripts and media rather than keeping a hidden
      // native page running until platform-view disposal or garbage collection.
      if (clearDocument) unawaited(_unload(controller));
    }
  }

  Future<void> _unload(WebViewController controller) async {
    try {
      await controller.loadHtmlString(_emptyDocument);
    } catch (_) {
      // The platform view may already have been disposed.
    }
  }

  bool _current(WebViewController controller) =>
      mounted && identical(_controller, controller);

  void _fail(WebViewController controller, {bool rendererGone = false}) {
    if (!_current(controller)) return;
    setState(() {
      _drop(clearDocument: !rendererGone);
      _failed = true;
    });
  }

  void _start() {
    try {
      final controller = WebViewController(
        onPermissionRequest: denyArtifactPermissionRequest,
      );
      setState(() => _controller = controller);
      _deadline = Timer(kWebPageDeadline, () => _fail(controller));
      unawaited(_configure(controller));
    } catch (_) {
      setState(() => _failed = true);
    }
  }

  Future<void> _configure(WebViewController controller) async {
    final bridge = ArtifactHtmlLinkBridge();
    bool active() => _current(controller) && _visible && _inForeground &&
        !_covered && _allowed && _isOnscreen();
    final policy = ArtifactHtmlNavigationPolicy(
      confirmExternal: (uri) async {
        if (!active()) return false;
        final filePath = widget.file.path;
        final route = ModalRoute.of(context);
        final strings = Strings.of(context);
        final accepted = await showHermesConfirmDialog(
          context: context,
          title: strings.vwHtmlLinkConfirmTitle,
          message: '${uri.host}\n$uri',
          confirmLabel: strings.commonOpen,
          cancelLabel: strings.commonCancel,
        );
        return accepted && mounted && _inForeground && _allowed &&
            widget.file.path == filePath && route?.isCurrent != false &&
            _isOnscreen();
      },
    );
    final intent = widget.onDraft == null ? null : HtmlPreviewIntent(
      live: () => active() && _loaded && !_accessible && !_scrolling,
      captureDraft: () => widget.onDraft,
    );
    _intent = intent;
    String? document;
    try {
      // The caller has already checked the private cache file and inline size.
      final html = utf8.decode(widget.file.readAsBytesSync(), allowMalformed: true);
      final sanitized = html
          .replaceAll(_linkTag, '<hermes-inert-link')
          .replaceAllMapped(_shadowRootAttr, (m) => 'data-inert-${m[0]}')
          .replaceAllMapped(_metaRefresh, (m) => 'data-inert-refresh=${m[1]}');
      document = buildGuardedArtifactHtml(
        sanitized,
        scriptsEnabled: true,
        linkBridge: bridge,
        interceptLinks: true,
        trustedPrelude: '$_networkGuard${_reduceMotion ? _reducedMotionCss : ''}',
      );
      await configureArtifactWebView(
        controller,
        policy: policy,
        onWebResourceError: (error) {
          if (error.isForMainFrame == true) _fail(controller);
        },
        onPageFinished: (_) async {
          final page = document;
          document = null;
          if (page == null || !_current(controller)) return;
          try {
            // Install into the blank, opaque page. Neither bridge secret is
            // included in a data URL or left in a page-owned script element.
            await controller.runJavaScript('''
(() => {
  document.open();
  const finish = document.close.bind(document);
  ${intent?.bootstrap ?? ''}
  document.write(${jsonEncode(page)});
  finish();
})();
''');
            if (!_current(controller)) return;
            _deadline?.cancel();
            setState(() => _loaded = true);
          } catch (_) {
            _fail(controller);
          }
        },
      );
      if (!_current(controller)) return;
      await silenceArtifactHtmlDialogs(controller);
      await controller.addJavaScriptChannel(
        ArtifactHtmlLinkBridge.channelName,
        onMessageReceived: (message) {
          if (!active() || !_loaded) return;
          final href = bridge.reportedHref(message.message);
          if (href == null) return;
          policy.registerLinkClick(href);
          if (href.isNotEmpty) {
            // The trusted click listener intercepted the default navigation.
            // Reuse the viewer's matching/confirmation policy for the link.
            policy.onNavigationRequest(NavigationRequest(url: href, isMainFrame: true));
          }
        },
      );
      if (intent != null) {
        await controller.addJavaScriptChannel(
          HtmlPreviewIntent.channelName,
          onMessageReceived: (m) => unawaited(intent.receive(controller, m.message)),
        );
      }
      if (!_current(controller)) return;
      await _watch.watch(controller, () => _fail(controller, rendererGone: true));
      if (!_current(controller)) {
        _watch.forget(controller);
        return;
      }
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      if (_current(controller)) await controller.loadHtmlString(_emptyDocument);
    } catch (_) {
      _fail(controller);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _position?.removeListener(_schedule);
    _position?.isScrollingNotifier.removeListener(_scrollChanged);
    _drop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Parent layout changes (composer, viewport, or transcript) can move the
    // card without changing the scroll offset.
    _schedule();
    final strings = Strings.of(context);
    final controller = _controller;
    final intent = _intent;
    return SizedBox(
      height: widget.height ?? 280,
      width: double.infinity,
      child: Semantics(
        container: true,
        label: strings.genMediaHtmlPreview,
        child: ClipRect(
          child: controller != null
              ? Listener(
                  behavior: HitTestBehavior.translucent,
                  onPointerDown: intent?.down,
                  onPointerMove: intent?.move,
                  onPointerUp: intent?.up,
                  onPointerCancel: (_) => intent?.clear(),
                  child: WebViewWidget(
                    key: const ValueKey('inline-html-card-webview'),
                    controller: controller,
                  ),
                )
              : _failed
              ? WebPageFailureView(
                  failure: const WebPageFailure(WebPageFailureKind.notMade),
                  onRetry: () => setState(() => _failed = false),
                )
              : Center(
                  child: _allowed
                      ? const SizedBox.shrink()
                      : TextButton(
                          key: const ValueKey('inline-html-card-run'),
                          onPressed: () => setState(() => _manual = true),
                          child: Text(strings.htmlPreviewRun),
                        ),
                ),
        ),
      ),
    );
  }
}
