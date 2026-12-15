// The gateway socket arms a 20 s ping timer when it connects. Disposing the
// client must cancel it at once: a peer that never answers the close frame
// would otherwise leave the timer re-arming after the client is gone.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/tui_gateway_client.dart';

class _RealHttp extends HttpOverrides {}

class _Ticket extends DashboardClient {
  _Ticket(int port)
    : super(host: '127.0.0.1', port: port, manualToken: 'unused');
  @override
  Future<DashboardWebSocketAuth> webSocketAuth() async =>
      const DashboardWebSocketAuth(queryName: 'ticket', credential: 'test');
}

void main() {
  testWidgets('closing the gateway cancels the WebSocket ping timer', (
    tester,
  ) async {
    HttpOverrides.global = _RealHttp();
    addTearDown(() => HttpOverrides.global = null);
    final server = (await tester.runAsync(
      () => HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    ))!;
    final held = <Socket>[];
    final upgraded = Completer<void>();
    final listening = server.listen((request) async {
      final key = request.headers.value('Sec-WebSocket-Key')!;
      final accept = base64Encode(
        sha1
            .convert(utf8.encode('${key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11'))
            .bytes,
      );
      final socket = await request.response.detachSocket(writeHeaders: false);
      held.add(socket);
      // A peer that reads but never answers the close frame: the dart:io
      // WebSocket only clears its ping timer on the peer's close echo.
      socket.listen((_) {});
      socket.write(
        'HTTP/1.1 101 Switching Protocols\r\n'
        'Upgrade: websocket\r\nConnection: Upgrade\r\n'
        'Sec-WebSocket-Accept: $accept\r\n\r\n',
      );
      await socket.flush();
      if (!upgraded.isCompleted) upgraded.complete();
    });
    addTearDown(() async {
      for (final socket in held) {
        socket.destroy();
      }
      await listening.cancel();
      await server.close(force: true);
    });

    final client = TuiGatewayClient(
      SavedConnection(
        id: 'ping-timer',
        label: 'Ping',
        host: '127.0.0.1',
        port: server.port,
        apiKey: 'k',
        dashboardUrl: 'http://127.0.0.1:${server.port}',
        kind: InstanceKind.vps,
      ),
      dashboard: _Ticket(server.port),
      heartbeatInterval: Duration.zero,
    );
    unawaited(client.connect().catchError((Object _) {}));
    // Real sockets and the fake-async zone take turns until the handshake has
    // completed and the client has armed its ping timer.
    for (var i = 0; i < 200 && !upgraded.isCompleted; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(upgraded.isCompleted, isTrue);
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }

    unawaited(client.close());
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(seconds: 30));
    expect(client.isClosed, isTrue);
  });
}
