import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/bots/data/fresh_profile.dart';
import 'package:hermes_android/core/services/bot_profile_client.dart';

void main() {
  test('fresh create omits clone and credentials unless sharing is acknowledged', () async {
    final calls = <(String, Map<String, dynamic>)>[];
    var lists = 0;
    final client = BotProfileClient((method, params) async {
      calls.add((method, params));
      if (method == 'profiles.list') {
        lists += 1;
        if (params['include_sessions'] == true) {
          return {
            'profiles': [
              {
                'name': 'nova',
                'canonical_session': {'id': 'chat-nova', 'title': 'Bot Chat'},
              },
            ],
          };
        }
        if (lists == 1) {
          return {
            'profiles': [
              {'name': 'default'},
            ],
          };
        }
        return {
          'profiles': [
            {'name': 'nova'},
          ],
        };
      }
      if (method == 'profiles.create') {
        return {
          'ok': true,
          'name': 'nova',
          'model_set': false,
          'model_error': 'provider has no credential',
          'warnings': ['soul was stored'],
        };
      }
      if (method == 'profiles.configure') {
        return {
          'applied': {'ui_meta': true},
        };
      }
      return {'ok': true};
    });

    final created = await client.createFresh(
      const FreshProfileRequest(
        name: 'nova',
        title: 'Nova',
        description: 'Research notes',
        personality: 'Calm and precise',
        toolsets: ['web'],
      ),
    );

    final create = calls.firstWhere((call) => call.$1 == 'profiles.create').$2;
    expect(create.containsKey('clone_from'), isFalse);
    expect(create['clone_from_default'], isFalse);
    expect(create['mirror_credentials'], isFalse);
    expect(create['share_auth'], isFalse);
    expect(create['no_skills'], isTrue);
    expect(create['keep_skills'], isFalse);
    expect(create['soul'], 'Calm and precise');
    expect(create['description'], 'Research notes');
    expect(create.containsKey('api_key'), isFalse);
    expect(calls.map((call) => call.$1), isNot(contains('session.history')));
    expect(
      calls.any(
        (call) =>
            call.$1 == 'profiles.configure' &&
            call.$2['enabled_toolsets'] != null,
      ),
      isTrue,
    );
    expect(created.name, 'nova');
    expect(created.canonicalSessionId, 'chat-nova');
    expect(created.warnings, ['soul was stored']);
    expect(created.modelError, 'provider has no credential');
  });

  test('advanced sharing opts in only after the warning is acknowledged', () async {
    final calls = <Map<String, dynamic>>[];
    final client = BotProfileClient((method, params) async {
      if (method == 'profiles.create') calls.add(params);
      if (method == 'profiles.list') {
        return {
          'profiles': [
            {'name': 'default'},
            if (params['include_sessions'] == true)
              {
                'name': 'nova',
                'canonical_session': {'id': 'chat-nova'},
              },
          ],
        };
      }
      return {'ok': true, 'name': 'nova', 'model_set': true};
    });

    await expectLater(
      client.createFresh(
        const FreshProfileRequest(name: 'nova', shareCredentials: true),
      ),
      throwsA(isA<ShareNotAcknowledged>()),
    );
    expect(calls, isEmpty);

    await client.createFresh(
      const FreshProfileRequest(
        name: 'nova',
        shareCredentials: true,
        shareAcknowledged: true,
        model: 'gpt',
        provider: 'openai',
        knownModels: {'gpt'},
      ),
    );
    expect(calls.single['mirror_credentials'], isTrue);
    expect(calls.single['share_auth'], isTrue);
    expect(calls.single.containsKey('clone_from'), isFalse);
    expect(calls.single['clone_from_default'], isFalse);
    expect(calls.single['model'], 'gpt');
    expect(calls.single['provider'], 'openai');
  });

  test('refuses a second default and credential text before any create', () async {
    final methods = <String>[];
    final client = BotProfileClient((method, params) async {
      methods.add(method);
      return {
        'profiles': [
          {'name': 'default'},
        ],
      };
    });
    await expectLater(
      client.createFresh(const FreshProfileRequest(name: 'default')),
      throwsA(isA<SecondOrchestratorRejected>()),
    );
    await expectLater(
      client.createFresh(
        const FreshProfileRequest(
          name: 'nova',
          description: 'api_key=sk-abcdefghij',
        ),
      ),
      throwsA(isA<CredentialMaterialRejected>()),
    );
    expect(methods, isNot(contains('profiles.create')));
  });
}
