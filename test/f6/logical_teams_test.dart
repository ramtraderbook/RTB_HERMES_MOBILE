import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hermes_android/core/bots/state/logical_teams.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('load finishing after disposal does not notify', () async {
    SharedPreferences.setMockInitialValues({});
    final store = LogicalTeams();
    var notifications = 0;
    store.addListener(() => notifications++);
    final loading = store.ensureLoaded();
    store.dispose();
    await loading;
    expect(notifications, 0);
  });

  test('malformed team fields throw FormatException', () {
    expect(
      () => LogicalTeam.fromJson({'id': 1, 'name': 'Team', 'coordinator': 'default', 'members': <String>[]}),
      throwsFormatException,
    );
  });

  test('failed load can be retried after storage is repaired', () async {
    SharedPreferences.setMockInitialValues({LogicalTeams.storageKey: 'not json'});
    final store = LogicalTeams();
    await expectLater(store.ensureLoaded(), throwsFormatException);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(LogicalTeams.storageKey, '[]');
    await store.ensureLoaded();
    expect(store.teams, isEmpty);
    store.dispose();
  });

  test('rejects non-list storage and non-object team entries', () async {
    for (final raw in ['{}', 'null', '[1]', '[null]']) {
      SharedPreferences.setMockInitialValues({LogicalTeams.storageKey: raw});
      final store = LogicalTeams();
      await expectLater(store.ensureLoaded(), throwsFormatException);
      expect(store.teams, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(LogicalTeams.storageKey), raw);
      store.dispose();
    }
  });

  test('persists all 30 members across instances', () async {
    SharedPreferences.setMockInitialValues({});
    final store = LogicalTeams();
    final members = List.generate(30, (i) => 'profile_$i');
    await store.create(LogicalTeam(id: 'team', name: 'Team', members: members));
    final reloaded = LogicalTeams();
    await reloaded.ensureLoaded();
    expect(reloaded.teams.single.members, members);
  });

  test('rejects invalid and duplicate teams without changing persisted data', () async {
    SharedPreferences.setMockInitialValues({});
    final store = LogicalTeams();
    await store.create(LogicalTeam(id: 'team', name: 'Team', members: ['a']));
    await expectLater(store.create(LogicalTeam(id: 'team', name: 'Other', members: [])), throwsArgumentError);
    await expectLater(store.create(LogicalTeam(id: '', name: 'Bad', members: [])), throwsArgumentError);
    await expectLater(store.create(LogicalTeam(id: 'other', name: 'Bad', members: ['a', 'a'])), throwsArgumentError);
    final reloaded = LogicalTeams();
    await reloaded.ensureLoaded();
    expect(reloaded.teams.single.members, ['a']);
  });
}
