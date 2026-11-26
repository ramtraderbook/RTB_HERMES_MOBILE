import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/notifications/quiet_policy.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('phone-local policy persists and matches profiles case-insensitively', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final policy = QuietPolicy(prefs);
    await policy.setProfileMuted('Bot', true);
    await policy.setQuietHours(enabled: true, startMinute: 1320, endMinute: 420);
    final reopened = QuietPolicy(prefs);
    expect(reopened.mutedProfiles, {'bot'});
    expect(reopened.isQuiet(profile: 'BOT', now: DateTime(2026, 1, 1, 12)), isTrue);
    expect(reopened.isQuiet(profile: '  BOT  ', now: DateTime(2026, 1, 1, 12)), isTrue);
    expect(reopened.isQuiet(now: DateTime(2026, 1, 1, 23)), isTrue);
    expect(reopened.isQuiet(now: DateTime(2026, 1, 2, 6, 59)), isTrue);
    expect(reopened.isQuiet(now: DateTime(2026, 1, 2, 7)), isFalse);
    expect(reopened.isQuiet(now: DateTime(2026, 1, 2, 12)), isFalse);
  });
}
