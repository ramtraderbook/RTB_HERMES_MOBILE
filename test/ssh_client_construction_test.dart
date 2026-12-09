import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/secure_storage.dart';
import 'package:hermes_android/core/services/ssh_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('constructs an SSH client with password credentials', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final manager = SshManager(SecureStorage(), await ConnectionManager.create(prefs));
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final accepted = server.first;
    final client = await manager.connectWith(
      SshConfig(host: '127.0.0.1', port: server.port, username: 'test', method: SshAuthMethod.password),
      const SshCredentials(password: 'password'),
      hostKeyScopes: const ['test'],
      onHostKey: (_) async => false,
    );
    final socket = await accepted;
    expect(client, isNotNull);
    expect(client.isClosed, isFalse);
    client.close();
    await socket.close();
  });
}
