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

  test('same-day window, inclusive start, equal bounds all day, invalid minutes rejected', () async {
    SharedPreferences.setMockInitialValues({});
    final policy = QuietPolicy(await SharedPreferences.getInstance());
    await policy.setQuietHours(enabled: true, startMinute: 13 * 60, endMinute: 15 * 60);
    expect(policy.inQuietHours(DateTime(2026, 1, 1, 13)), isTrue);
    expect(policy.inQuietHours(DateTime(2026, 1, 1, 15)), isFalse);
    expect(policy.inQuietHours(DateTime(2026, 1, 1, 12, 59)), isFalse);
    await policy.setQuietHours(enabled: true, startMinute: 600, endMinute: 600);
    expect(policy.inQuietHours(DateTime(2026, 1, 1, 3)), isTrue);
    await policy.setQuietHours(enabled: false, startMinute: 600, endMinute: 600);
    expect(policy.inQuietHours(DateTime(2026, 1, 1, 3)), isFalse);
    expect(() => policy.setQuietHours(enabled: true, startMinute: 1440, endMinute: 0), throwsArgumentError);
  });
}
