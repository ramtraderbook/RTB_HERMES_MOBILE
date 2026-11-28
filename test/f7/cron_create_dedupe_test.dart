import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/models/cron_job.dart';
import 'package:hermes_android/core/services/cron_repository.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A fake Hermes cron store. A POST may be applied and still fail to answer
/// ([failAfterApply]), which is the ambiguous case reconciliation handles.
class _Server {
  final jobs = <Map<String, dynamic>>[];
  int posts = 0;
  int lists = 0;
  Object? failAfterApply;
  Object? failWithoutApply;
  http.Response? postResponse;
  bool listFails = false;
  int _next = 0;

  CronRepository repo() => CronRepository(DashboardClient(
        host: 'hermes.local',
        useHttps: true,
        manualToken: 'token',
        httpClientOverride: MockClient((request) async {
          if (request.method == 'POST') {
            posts++;
            if (failWithoutApply != null) throw failWithoutApply!;
            if (postResponse != null) return postResponse!;
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final prompt = body['prompt'] as String;
            final job = {
              'id': 'job-${_next++}',
              'name': body['name'] ?? (prompt.trim().length > 50 ? prompt.trim().substring(0, 50) : prompt.trim()).trim(),
              'prompt': prompt,
              'schedule': body['schedule'],
              if (body['timezone'] != null) 'timezone': body['timezone'],
              'deliver': body['deliver'],
            };
            jobs.add(job);
            if (failAfterApply != null) throw failAfterApply!;
            return http.Response(jsonEncode(job), 200);
          }
          lists++;
          if (listFails) return http.Response('failed', 500);
          return http.Response(jsonEncode(jobs), 200);
        }),
      ));
}

Future<dynamic> create(CronRepository repo, {String name = 'name', String prompt = 'prompt', String? timezone}) => repo.create(
      name: name, prompt: prompt, schedule: '0 9 * * *',
      deliver: 'local', model: '', provider: '', timezone: timezone,
    );

void main() {
  test('concurrent identical creates share one post', () async {
    final server = _Server();
    final repo = server.repo();
    final first = create(repo);
    final second = create(repo);
    expect(identical(first, second), isTrue);
    await Future.wait([first, second]);
    expect(server.posts, 1);
    expect(server.jobs, hasLength(1));
  });

  test('a timeout after the server applied the create returns the new job', () async {
    final server = _Server()..failAfterApply = TimeoutException('lost');
    final job = await create(server.repo());
    expect(job.id, 'job-0');
    expect(server.posts, 1);
  });

  test('a pre-existing identical job is never taken for the failed create', () async {
    final server = _Server();
    server.jobs.add({'id': 'old', 'name': 'name', 'prompt': 'prompt', 'schedule': '0 9 * * *', 'deliver': 'local'});
    final error = TimeoutException('lost');
    server.failWithoutApply = error;
    await expectLater(create(server.repo()), throwsA(same(error)));
  });

  test('an unnamed routine is matched by the name Hermes derives', () async {
    final server = _Server()..failAfterApply = http.ClientException('connection lost');
    final job = await create(server.repo(), name: '', prompt: 'Summarize the market every morning');
    expect(job.name, 'Summarize the market every morning');
  });

  test('a different timezone is a different create', () async {
    final server = _Server();
    server.jobs.add({'id': 'old', 'name': 'name', 'prompt': 'prompt', 'schedule': '0 9 * * *', 'timezone': 'UTC', 'deliver': 'local'});
    final repo = server.repo();
    final job = await create(repo, timezone: 'America/Guayaquil');
    expect(job.id, 'job-0');
    expect(server.posts, 1);
  });

  test('once settled, the same create posts again (after a delete, for example)', () async {
    final server = _Server();
    final repo = server.repo();
    await create(repo);
    server.jobs.clear();
    await create(repo);
    expect(server.posts, 2);
  });

  test('5xx after apply reconciles; 4xx does not list after the POST', () async {
    final server = _Server()..failAfterApply = const DashboardHttpException(500, body: 'failed');
    expect((await create(server.repo())).id, 'job-0');
    final bad = _Server()..postResponse = http.Response('bad', 400);
    await expectLater(create(bad.repo()), throwsA(isA<DashboardHttpException>()));
    expect(bad.lists, 1); // only the snapshot taken before the POST
  });

  test('without a snapshot the ambiguous failure is reported as is', () async {
    final server = _Server()
      ..listFails = true
      ..failAfterApply = TimeoutException('lost');
    await expectLater(create(server.repo()), throwsA(isA<TimeoutException>()));
  });

  test('bot routine without a name is named from the task, not the safety rule', () async {
    final bodies = <Map<String, dynamic>>[];
    final repo = CronRepository(
      DashboardClient(host: 'hermes.local', useHttps: true, manualToken: 'token', httpClientOverride: MockClient((request) async {
        if (request.method == 'POST') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          bodies.add(body);
          return http.Response(jsonEncode({'id': 'b1', ...body}), 200);
        }
        return http.Response('[]', 200);
      })),
      profile: 'builder',
      botRoutines: true,
    );
    await repo.create(name: '', prompt: 'Check the prices', schedule: '0 9 * * *', deliver: 'bot-chat', model: '', provider: '');
    expect(bodies.single['name'], '[bot:builder] Check the prices');
    expect((bodies.single['prompt'] as String).startsWith(CronRepository.safetyRule), isTrue);
    expect(CronRepository.withoutSafetyRule(bodies.single['prompt'] as String), 'Check the prices');
  });

  test('a blueprint job gets the safety rule by a follow-up edit; identical taps post once', () async {
    final requests = <String>[];
    final repo = CronRepository(DashboardClient(host: 'hermes.local', useHttps: true, manualToken: 'token', httpClientOverride: MockClient((request) async {
      requests.add('${request.method} ${request.url.path}');
      if (request.url.path.endsWith('/blueprints/instantiate')) {
        return http.Response(jsonEncode({'id': 'bp1', 'name': 'Digest', 'prompt': 'Summarize mail', 'schedule': '0 8 * * *', 'deliver': 'local'}), 200);
      }
      if (request.method == 'PUT') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final updates = body['updates'] as Map<String, dynamic>;
        return http.Response(jsonEncode({'id': 'bp1', 'name': 'Digest', 'prompt': updates['prompt'], 'schedule': '0 8 * * *', 'deliver': 'local'}), 200);
      }
      return http.Response('[]', 200);
    })));
    const blueprint = AutomationBlueprint(key: 'mail-digest', title: 'Mail digest', description: '', category: '', tags: [], fields: []);
    final first = repo.instantiateBlueprint(blueprint, const {'when': '8'});
    final second = repo.instantiateBlueprint(blueprint, const {'when': '8'});
    expect(identical(first, second), isTrue);
    final job = await first;
    expect(job.prompt, CronRepository.withSafetyRule('Summarize mail'));
    expect(requests.where((r) => r.endsWith('/blueprints/instantiate')), hasLength(1));
    expect(requests.where((r) => r.startsWith('PUT ')), hasLength(1));
  });
}
