import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/cron_repository.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  Future<dynamic> create(CronRepository repo) => repo.create(
    name: 'name', prompt: 'prompt', schedule: '0 9 * * *',
    deliver: 'local', model: '', provider: '',
  );
  const job = {'id': 'one', 'name': 'name', 'prompt': 'prompt', 'schedule': '0 9 * * *'};

  test('concurrent creates share one post', () async {
    final response = Completer<http.Response>();
    var posts = 0;
    final repo = CronRepository(DashboardClient(host: 'hermes.local', manualToken: 'token', httpClientOverride: MockClient((request) {
      posts++;
      return response.future;
    })));
    final first = create(repo);
    final second = create(repo);
    expect(identical(first, second), isTrue);
    response.complete(http.Response(jsonEncode(job), 200));
    await Future.wait([first, second]);
    expect(posts, 1);
  });

  test('timeout reconciles and retry does not post', () async {
    var posts = 0;
    var lists = 0;
    final repo = CronRepository(DashboardClient(host: 'hermes.local', manualToken: 'token', httpClientOverride: MockClient((request) async {
      if (request.method == 'POST') { posts++; throw TimeoutException('lost'); }
      lists++;
      expect(request.url.queryParameters['profile'], 'default');
      return http.Response(jsonEncode([job]), 200);
    })));
    expect((await create(repo)).id, 'one');
    expect((await create(repo)).id, 'one');
    expect(posts, 1);
    expect(lists, 1);
  });

  test('timeout without match retains original error', () async {
    final error = TimeoutException('lost');
    var lists = 0;
    final repo = CronRepository(DashboardClient(host: 'hermes.local', manualToken: 'token', httpClientOverride: MockClient((request) async {
      if (request.method == 'POST') throw error;
      lists++;
      return http.Response('[]', 200);
    })));
    await expectLater(create(repo), throwsA(same(error)));
    expect(lists, 1);
  });

  test('multiple matches retain original error without retrying POST', () async {
    final error = TimeoutException('lost');
    var posts = 0;
    final repo = CronRepository(DashboardClient(host: 'hermes.local', manualToken: 'token', httpClientOverride: MockClient((request) async {
      if (request.method == 'POST') { posts++; throw error; }
      return http.Response(jsonEncode([job, {...job, 'id': 'two'}]), 200);
    })));
    await expectLater(create(repo), throwsA(same(error)));
    await expectLater(create(repo), throwsA(same(error)));
    expect(posts, 1);
  });

  test('5xx reconciles', () async {
    var lists = 0;
    final repo = CronRepository(DashboardClient(host: 'hermes.local', manualToken: 'token', httpClientOverride: MockClient((request) async {
      if (request.method == 'POST') return http.Response('failed', 500);
      lists++;
      return http.Response(jsonEncode([job]), 200);
    })));
    expect((await create(repo)).id, 'one');
    expect(lists, 1);
  });

  test('connection error reconciles', () async {
    var lists = 0;
    final repo = CronRepository(DashboardClient(host: 'hermes.local', manualToken: 'token', httpClientOverride: MockClient((request) async {
      if (request.method == 'POST') throw http.ClientException('connection lost');
      lists++;
      return http.Response(jsonEncode([job]), 200);
    })));
    expect((await create(repo)).id, 'one');
    expect(lists, 1);
  });

  test('listing failure surfaces original error', () async {
    final error = TimeoutException('lost');
    var lists = 0;
    final repo = CronRepository(DashboardClient(host: 'hermes.local', manualToken: 'token', httpClientOverride: MockClient((request) async {
      if (request.method == 'POST') throw error;
      lists++;
      return http.Response('failed', 500);
    })));
    await expectLater(create(repo), throwsA(same(error)));
    expect(lists, 1);
  });

  test('4xx does not list jobs', () async {
    var lists = 0;
    final repo = CronRepository(DashboardClient(host: 'hermes.local', manualToken: 'token', httpClientOverride: MockClient((request) async {
      if (request.method == 'POST') return http.Response('bad', 400);
      lists++;
      return http.Response('[]', 200);
    })));
    await expectLater(create(repo), throwsA(isA<DashboardHttpException>()));
    expect(lists, 0);
  });
}
