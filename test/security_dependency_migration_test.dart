import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hermes_android/core/services/secure_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  test('reads old default secrets without enabling destructive reset', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final values = <String, String>{};
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      final args = Map<String, dynamic>.from(call.arguments as Map);
      if (call.method == 'write') values[args['key'] as String] = args['value'] as String;
      if (call.method == 'read') return values[args['key']];
      return null;
    });
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    });
    await const FlutterSecureStorage().write(key: 'api_key_old', value: 'secret');
    expect(await SecureStorage().readApiKey('old'), 'secret');
    final options = Map<String, dynamic>.from((calls.last.arguments as Map)['options'] as Map);
    expect(options['resetOnError'], 'false');
    expect(options['migrateOnAlgorithmChange'], 'true');
    expect(options['preferencesKeyPrefix'], '');
    expect(options['storageNamespace'], '');
    expect(values, {'api_key_old': 'secret'});
  });
}
