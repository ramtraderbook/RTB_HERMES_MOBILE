// F3 D1 (JD round 2, F1): the Dashboard POST /api/profiles fallback used by
// "New bot" when profiles.create is unavailable must also be fresh by default.
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

SavedConnection _saved() => SavedConnection(
  id: 'legacy-create',
  label: 'Legacy',
  host: 'h.example',
  port: 443,
  apiKey: '',
  dashboardUrl: 'https://h.example/',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  Future<Map<String, dynamic>> postedBody(
    Future<void> Function(DashboardClient) create,
  ) async {
    Map<String, dynamic>? body;
    final client = MockClient((request) async {
      if (request.method == 'POST' &&
          request.url.path.endsWith('/api/profiles')) {
        body = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response('{"ok":true,"name":"nova"}', 200);
      }
      return http.Response('window.__HERMES_SESSION_TOKEN__="synthetic";', 200);
    });
    final dash = DashboardClient.lazy(_saved(), httpClientOverride: client);
    addTearDown(dash.close);
    await create(dash);
    expect(body, isNotNull, reason: 'POST /api/profiles was not sent');
    return body!;
  }

  test(
    'default legacy create is fresh: no clone, no credentials, no skills',
    () async {
      final body = await postedBody((d) => d.createProfile(name: 'nova'));
      expect(body['clone_from_default'], false);
      expect(body.containsKey('clone_from'), isFalse);
      expect(body['mirror_credentials'], false);
      expect(body['share_auth'], false);
      expect(body['no_skills'], true);
    },
  );

  test(
    'an explicit clone keeps skills but still does not share credentials',
    () async {
      final body = await postedBody(
        (d) => d.createProfile(name: 'nova', cloneFrom: 'analyst'),
      );
      expect(body['clone_from'], 'analyst');
      expect(body['clone_from_default'], false);
      expect(body['mirror_credentials'], false);
      expect(body['share_auth'], false);
      expect(body['no_skills'], false);
    },
  );

  test('sharing credentials is an explicit opt-in', () async {
    final body = await postedBody(
      (d) => d.createProfile(name: 'nova', shareAuth: true),
    );
    expect(body['mirror_credentials'], true);
    expect(body['share_auth'], true);
  });

  test('a picked skill is keep_skills and an unpicked one is not', () async {
    final body = await postedBody(
      (d) => d.createProfile(name: 'nova', keepSkills: const ['web']),
    );
    expect(body['no_skills'], true);
    expect(body['keep_skills'], ['web']);
    expect(body['keep_skills'], isNot(contains('memory')));
    expect(body.containsKey('clone_from'), isFalse);
    expect(body['mirror_credentials'], false);
  });
}
