import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/notifications/notification_service.dart';

void main() {
  test('inbox notification retains its read marker through the open payload', () {
    final open = NotificationOpen.tryParse(jsonEncode({
      'conn': 'connection',
      'sid': 'session-1',
      'profile': 'work',
      'inbox': true,
    }));
    expect(open, isNotNull);
    expect(jsonDecode(open!.toPayload())['inbox'], isTrue);
    expect(open.sessionId, 'session-1');
    expect(open.profile, 'work');
  });

  test('ordinary session notification does not gain an inbox marker', () {
    final open = NotificationOpen.tryParse(jsonEncode({
      'conn': 'connection',
      'sid': 'session-1',
    }));
    expect(open, isNotNull);
    expect(jsonDecode(open!.toPayload()).containsKey('inbox'), isFalse);
  });
}
