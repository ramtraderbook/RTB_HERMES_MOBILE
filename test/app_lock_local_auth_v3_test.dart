import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/app_lock.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Authentication implements LocalAuthentication {
  _Authentication(this.pending);
  final Completer<bool> pending;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #authenticate) return pending.future;
    return super.noSuchMethod(invocation);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final error in <Object>[
    const LocalAuthException(code: LocalAuthExceptionCode.userCanceled),
    Exception('authentication failed'),
  ]) {
    test('authentication failure keeps App Lock locked: $error', () async {
      SharedPreferences.setMockInitialValues({'app_lock_enabled': true});
      final prefs = await SharedPreferences.getInstance();
      final pending = Completer<bool>();
      final lock = AppLockService(prefs, localAuth: _Authentication(pending));
      addTearDown(lock.releaseDisclosure);
      expect(lock.locked.value, isTrue);
      final result = lock.authenticateBiometric(reason: 'unlock');
      expect(lock.authInProgress, isTrue);
      pending.completeError(error);
      expect(await result, isFalse);
      expect(lock.locked.value, isTrue);
      expect(lock.authInProgress, isFalse);
    });
  }
}
