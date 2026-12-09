import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/connection_status.dart';
import 'package:hermes_android/core/services/tui_gateway_client.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class Ticket extends DashboardClient {
  Ticket() : super(host: '127.0.0.1', port: 1, manualToken: 'unused');
  @override
  Future<DashboardWebSocketAuth> webSocketAuth() async =>
      const DashboardWebSocketAuth(queryName: 'ticket', credential: 'test');
}

class Channel implements WebSocketChannel {
  final incoming = StreamController<dynamic>();
  final sent = <String>[];
  int? code;
  @override
  int? get closeCode => code;
  @override
  String? get closeReason => null;
  @override
  Future<void> get ready async {}
  @override
  Stream<dynamic> get stream => incoming.stream;
  @override
  late final WebSocketSink sink = Sink(this);
  void announce() => incoming.add(jsonEncode({'jsonrpc': '2.0', 'method': 'event', 'params': {'type': 'gateway.ready', 'payload': <String, dynamic>{}}}));
  Future<void> peerClose(int value) async { code = value; await incoming.close(); }
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
class Sink implements WebSocketSink {
  Sink(this.channel);
  final Channel channel;
  @override
  void add(dynamic data) => channel.sent.add(data as String);
  @override
  Future<void> get done => Future<void>.value();
  @override
  Future<void> close([int? closeCode, String? closeReason]) async {
    if (!channel.incoming.isClosed) await channel.incoming.close();
  }
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('other supported locales use the English relay wording', () {
    for (final language in ['de', 'fr', 'it', 'ja', 'ko', 'pt', 'zh']) {
      final strings = lookupStrings(Locale(language));
      expect(strings.relayGatewayUnavailable, 'Hermes gateway unavailable', reason: language);
      expect(strings.relayGatewayLost, 'Connection to the Hermes gateway lost', reason: language);
    }
  });
  for (final (code, english, spanish) in [
    (4513, 'Hermes gateway unavailable', 'Gateway de Hermes no disponible'),
    (4514, 'Connection to the Hermes gateway lost', 'Se perdió la conexión con el gateway de Hermes'),
  ]) {
    test('relay close $code publishes localized state and retains backoff', () async {
      final channel = Channel();
      final client = TuiGatewayClient(
        SavedConnection(id: 'relay-$code', label: 'relay', host: '127.0.0.1', port: 1, apiKey: '', dashboardUrl: 'http://127.0.0.1:1'),
        dashboard: Ticket(), channelFactory: (_, _) => channel,
        heartbeatInterval: Duration.zero,
        reconnectBackoff: GatewayReconnectBackoff(random: () => 1, base: const Duration(seconds: 2)),
      );
      final registry = ConnectionStatusRegistry();
      registry.bind('relay-$code', client);
      addTearDown(client.close);
      final errors = <Object>[];
      final subscription = client.events.listen((_) {}, onError: errors.add);
      addTearDown(subscription.cancel);
      final connecting = client.connect();
      await Future<void>.delayed(Duration.zero);
      channel.announce();
      await connecting;
      final pending = client.submitPrompt('runtime', 'hello');
      final result = expectLater(pending, throwsA(isA<TuiGatewayRpcError>()));
      await Future<void>.delayed(Duration.zero);
      await channel.peerClose(code);
      await result;
      await Future<void>.delayed(Duration.zero);
      final status = registry.currentRaw('relay-$code')!;
      expect(connectionStatusWord(lookupStrings(const Locale('en')), status.kind), english);
      expect(connectionStatusWord(lookupStrings(const Locale('es')), status.kind), spanish);
      expect(client.isConnected, isFalse);
      expect(client.isBackingOff, isTrue);
      expect(status.attempt, 1);
      expect(errors, hasLength(1));
    });
  }
  test('relay loss recovers through the paced reconnect', () async {
    final channels = <Channel>[];
    final client = TuiGatewayClient(
      SavedConnection(id: 'relay-recovery', label: 'relay', host: '127.0.0.1', port: 1, apiKey: '', dashboardUrl: 'http://127.0.0.1:1'),
      dashboard: Ticket(), channelFactory: (_, _) {
        final channel = Channel();
        channels.add(channel);
        return channel;
      },
      heartbeatInterval: Duration.zero,
      reconnectBackoff: GatewayReconnectBackoff(random: () => 1, base: const Duration(milliseconds: 100)),
    );
    final registry = ConnectionStatusRegistry()..bind('relay-recovery', client);
    addTearDown(client.close);
    final subscription = client.events.listen((_) {}, onError: (_) {});
    addTearDown(subscription.cancel);
    final first = client.connect();
    await Future<void>.delayed(Duration.zero);
    channels.single.announce();
    await first;
    await channels.single.peerClose(4514);
    final reconnect = client.connect();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(channels, hasLength(1));
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(channels, hasLength(2));
    channels.last.announce();
    await reconnect;
    expect(client.isConnected, isTrue);
    expect(registry.currentRaw('relay-recovery')!.kind, ConnectionStatusKind.connected);
  });

  test('4513 before ready fails a pending send without writing a prompt', () async {
    final channel = Channel();
    final client = TuiGatewayClient(
      SavedConnection(id: 'relay-cold', label: 'relay', host: '127.0.0.1', port: 1, apiKey: '', dashboardUrl: 'http://127.0.0.1:1'),
      dashboard: Ticket(), channelFactory: (_, _) => channel,
      heartbeatInterval: Duration.zero,
      reconnectBackoff: GatewayReconnectBackoff(random: () => 1, base: const Duration(seconds: 2)),
    );
    final registry = ConnectionStatusRegistry()..bind('relay-cold', client);
    addTearDown(client.close);
    final send = expectLater(client.submitPrompt('runtime', 'hello'), throwsA(isA<TuiGatewayRpcError>()));
    await Future<void>.delayed(Duration.zero);
    await channel.peerClose(4513);
    await send;
    expect(channel.sent.where((frame) => frame.contains('prompt.submit')), isEmpty);
    expect(connectionStatusWord(lookupStrings(const Locale('en')), registry.currentRaw('relay-cold')!.kind), 'Hermes gateway unavailable');
    expect(client.isBackingOff, isTrue);
  });
}
