import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hermes_android/core/bots/state/logical_teams.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
