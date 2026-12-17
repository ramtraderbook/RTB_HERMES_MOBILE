import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:uuid/uuid.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// Draft insertion only. The callback has no access to the send pipeline.
typedef HtmlPreviewDraft = Future<bool> Function(String text);

/// Compatibility with the upstream `window.hermes.send` and declarative
/// `data-hermes-send` APIs. Success here means a draft, not a submitted turn.
/// The nonce enters only through the app-owned bootstrap, not the document.
const _intentScript = r'''
((token, receiptKey) => {
  'use strict';
  const post = HermesPreview.postMessage.bind(HermesPreview);
  const trim = Function.call.bind(String.prototype.trim);
  const current = Object.getOwnPropertyDescriptor(window, 'event')?.get
    || Object.getOwnPropertyDescriptor(Window.prototype, 'event')?.get;
  const currentEvent = current?.bind(window);
  const phase = Function.call.bind(Object.getOwnPropertyDescriptor(Event.prototype, 'eventPhase').get);
  const closest = Function.call.bind(Element.prototype.closest);
  const attr = Function.call.bind(Element.prototype.getAttribute);
  const PromiseType = Promise, resolve = Promise.resolve.bind(Promise);
  const after = setTimeout.bind(window), cancel = clearTimeout.bind(window);
  const waiting = Object.create(null);
  const overLimit = ' '.repeat(501);
  let click, used, seq = 0;
  function expose(key, value) {
    Object.defineProperty(window, key, {value, configurable:false, writable:false});
  }
  expose('__hermesPreviewAck', (key, id, ack) => {
    if (key === receiptKey && waiting[id]) waiting[id](ack);
  });
  function send(value) {
    if (!click || used || !click.isTrusted || !currentEvent || currentEvent() !== click || !phase(click))
      return resolve({ok:false,error:'undelivered'});
    used = true;
    const prompt = typeof value === 'string' ? trim(value) : '';
    const id = ++seq;
    return new PromiseType(done => {
      const timer = after(() => {
        delete waiting[id];
        done({ok:false,error:'undelivered'});
      }, 25000);
      waiting[id] = ack => { cancel(timer); delete waiting[id]; done(ack); };
      post(token + ':' + id + ':' + (prompt.length > 500 ? overLimit : prompt));
    });
  }
  expose('hermes', Object.freeze({send, maxLength:500}));
  addEventListener('click', event => {
    if (!event.isTrusted) return;
    click = event;
    used = false;
    const target = event.target;
    const button = target instanceof Element ? closest(target, '[data-hermes-send]') : null;
    if (button) {
      event.preventDefault();
      send(attr(button, 'data-hermes-send'));
    }
  }, true);
})
''';

class HtmlPreviewIntent {
  HtmlPreviewIntent({required this.live, required this.captureDraft});

  static const channelName = 'HermesPreview';
  static const maxLength = 500;
  static final _callId = RegExp(r'([1-9][0-9]{0,15}):');
  final bool Function() live;
  final HtmlPreviewDraft? Function() captureDraft;
  final _token = const Uuid().v4();
  final _receiptKey = const Uuid().v4();
  final _clock = Stopwatch()..start();
  PointerDownEvent? _down;
  HtmlPreviewDraft? _draftTarget;
  int? _tapAt;
  int? _acceptedAt;
  bool _pending = false;
  bool _disposed = false;

  String get bootstrap => '$_intentScript("$_token","$_receiptKey");';

  void down(PointerDownEvent event) {
    final single = _down == null;
    clear();
    if (single && event.buttons == kPrimaryButton && live()) {
      _down = event;
      _draftTarget = captureDraft();
    }
  }

  void move(PointerEvent event) {
    final down = _down;
    if (down != null && down.pointer == event.pointer &&
        (event.position - down.position).distance >= kTouchSlop) {
      clear();
    }
  }

  void up(PointerUpEvent event) {
    move(event);
    final down = _down;
    if (down == null || down.pointer != event.pointer) return;
    _down = null;
    if (event.timeStamp - down.timeStamp <= kLongPressTimeout && live()) {
      _tapAt = _clock.elapsedMilliseconds;
    } else {
      clear();
    }
  }

  void clear() {
    _down = null;
    _tapAt = null;
    _draftTarget = null;
  }

  Future<void> receive(WebViewController controller, String packet) async {
    if (_disposed || !packet.startsWith('$_token:')) return;
    final match = _callId.matchAsPrefix(packet, _token.length + 1);
    if (match == null) return;
    final id = int.parse(match[1]!);
    if (id > 9007199254740991) return;
    final now = _clock.elapsedMilliseconds;
    final tap = _tapAt;
    final draft = _draftTarget;
    clear(); // A malformed or rejected request still consumes this tap.
    String? error;
    if (draft == null || tap == null || now - tap > 750 || !live()) {
      error = 'undelivered';
    } else if (packet.length - match.end > maxLength) {
      error = 'too_long';
    } else if (_pending || (_acceptedAt != null && now - _acceptedAt! < 1000)) {
      error = 'throttled';
    } else {
      final text = packet.substring(match.end).trim();
      if (text.isEmpty || text.contains('\u0000')) {
        error = 'invalid';
      } else {
        _acceptedAt = now;
        _pending = true;
        try {
          if (!await draft(text)) error = 'undelivered';
        } catch (_) {
          error = 'undelivered';
        } finally {
          _pending = false;
        }
      }
    }
    if (_disposed) return;
    final ack = jsonEncode({
      'ok': error == null,
      if (error == 'too_long') 'maxLength': maxLength,
      if (error != null) 'error': error else 'draft': true,
    });
    try {
      await controller.runJavaScript(
        'window.__hermesPreviewAck("$_receiptKey",$id,$ack)',
      );
    } catch (_) {
      // A paused or crashed card no longer needs its receipt.
    }
  }

  void dispose() {
    _disposed = true;
    clear();
    _clock.stop();
  }
}
