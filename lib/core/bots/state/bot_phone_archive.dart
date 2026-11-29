import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Profiles hidden on this phone only.
///
/// This is UI metadata. It never calls Hermes: archive does not delete,
/// export, or write `ui_meta`. The label in the roster says so (S8).
final class BotPhoneArchive extends ChangeNotifier {
  BotPhoneArchive();

  static final BotPhoneArchive instance = BotPhoneArchive();

  static const storageKey = 'f3_phone_archive_v1';

  final Set<String> _names = {};
  Future<void>? _loading;
  SharedPreferences? _prefs;

  Set<String> get names => Set.unmodifiable(_names);

  /// Always true: callers can show that this set is not server state.
  bool get phoneOnly => true;

  bool contains(String name) => _names.contains(name);

  Future<void> ensureLoaded() {
    return _loading ??= _load();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _prefs = prefs;
      _names
        ..clear()
        ..addAll(prefs.getStringList(storageKey) ?? const []);
      _names.remove('default');
      notifyListeners();
    } on Object {
      // Tests and a phone without the plugin keep the in-memory set.
    }
  }

  /// Hides [name] on this phone. `default` stays visible.
  Future<void> archive(String name) async {
    if (name == 'default' || name.isEmpty) return;
    if (_names.add(name)) {
      notifyListeners();
      await _persist();
    }
  }

  Future<void> restore(String name) async {
    if (_names.remove(name)) {
      notifyListeners();
      await _persist();
    }
  }

  Future<void> _persist() async {
    final prefs = _prefs;
    if (prefs == null) return;
    final stored = _names.toList()..sort();
    await prefs.setStringList(storageKey, stored);
  }

  @visibleForTesting
  void debugReset() {
    _names.clear();
    _loading = null;
    _prefs = null;
    notifyListeners();
  }
}

/// Phone archive never calls [gateway]. The callback is the profile writer
/// the rest of Bot Mode uses, so a test can prove this path sends nothing.
Future<void> archiveOnThisPhone({
  required BotPhoneArchive archive,
  required String name,
  required Future<Map<String, dynamic>> Function(
    String method,
    Map<String, dynamic> params,
  )
  gateway,
}) async {
  await archive.archive(name);
  if (!archive.phoneOnly) {
    await gateway('profiles.configure', {'name': name});
  }
}
