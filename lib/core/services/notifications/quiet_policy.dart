import 'package:shared_preferences/shared_preferences.dart';

/// Phone-only notification silence: bots (profiles) the owner muted and a
/// daily quiet-hours window. Silencing never drops a notice — it is posted
/// without sound or vibration and stays in the inbox. Failures and approval
/// requests are not silenced by callers (see [NotificationService]).
class QuietPolicy {
  QuietPolicy(this._prefs);

  final SharedPreferences _prefs;

  static const _mutedKey = 'rtb.notifications.muted_profiles';
  static const _enabledKey = 'rtb.notifications.quiet_enabled';
  static const _startKey = 'rtb.notifications.quiet_start';
  static const _endKey = 'rtb.notifications.quiet_end';

  Set<String> get mutedProfiles =>
      {for (final p in _prefs.getStringList(_mutedKey) ?? const <String>[]) p.toLowerCase()};

  bool get quietHoursEnabled => _prefs.getBool(_enabledKey) ?? false;

  /// Minutes since local midnight (0..1439).
  int get quietStartMinute => _prefs.getInt(_startKey) ?? 22 * 60;
  int get quietEndMinute => _prefs.getInt(_endKey) ?? 7 * 60;

  Future<void> setProfileMuted(String profile, bool muted) async {
    final next = mutedProfiles;
    final key = profile.trim().toLowerCase();
    if (key.isEmpty) return;
    muted ? next.add(key) : next.remove(key);
    await _prefs.setStringList(_mutedKey, next.toList()..sort());
  }

  Future<void> setQuietHours({required bool enabled, required int startMinute, required int endMinute}) async {
    if (startMinute < 0 || startMinute >= 1440 || endMinute < 0 || endMinute >= 1440) {
      throw ArgumentError('quiet hours must be minutes within a day');
    }
    await _prefs.setBool(_enabledKey, enabled);
    await _prefs.setInt(_startKey, startMinute);
    await _prefs.setInt(_endKey, endMinute);
  }

  /// True when the window [start, end) contains [now]; it may cross midnight.
  /// Equal start and end mean the whole day (the switch is on, so it must
  /// silence something).
  bool inQuietHours(DateTime now) {
    if (!quietHoursEnabled) return false;
    final m = now.hour * 60 + now.minute;
    final start = quietStartMinute, end = quietEndMinute;
    if (start == end) return true;
    return start < end ? (m >= start && m < end) : (m >= start || m < end);
  }

  bool isQuiet({String? profile, required DateTime now}) =>
      (profile != null && mutedProfiles.contains(profile.trim().toLowerCase())) || inQuietHours(now);
}
