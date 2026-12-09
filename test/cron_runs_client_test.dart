import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/cron_runs_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('does not attribute an output when another row shares its second', () async {
    final preview = await CronRunsClient.executionPreview(
      apiGet: (_) async => {'runs': [
        {'id': 'cron_output:job:20261004_101500', 'source': 'cron_output', 'ended_at': 100, 'preview': 'second output'},
        {'id': 'cron_output:job:exec:0', 'source': 'cron_output', 'ended_at': 100.35, 'preview': null},
      ]},
      jobId: 'job', profile: 'default', claimedAt: 99, finishedAt: 100.2,
    );
    expect(preview, isNull);
  });

  test('withholds both same-second documents even if one is outside the window', () async {
    final preview = await CronRunsClient.executionPreview(
      apiGet: (_) async => {'runs': [
        {'id': 'document-one', 'source': 'cron_output', 'ended_at': 100, 'preview': 'first'},
        {'id': 'document-two', 'source': 'cron_output', 'ended_at': 100.35, 'preview': 'second'},
      ]},
      jobId: 'job', profile: 'default', claimedAt: 99, finishedAt: 100.2,
    );
    expect(preview, isNull);
  });

  test('preserves a unique output preview', () async {
    final preview = await CronRunsClient.executionPreview(
      apiGet: (_) async => {'runs': [
        {'id': 'output', 'source': 'cron_output', 'ended_at': 100, 'preview': 'result'},
      ]},
      jobId: 'job', profile: 'default', claimedAt: 99, finishedAt: 101,
    );
    expect(preview, 'result');
  });
  test('bloquea dashboard HTTP público antes de crear el cliente', () {
    var hits = 0;
    final client = MockClient((_) async {
      hits++;
      return http.Response('{}', 200);
    });

    expect(
      () => CronRunsClient(
        host: 'dashboard.example.com',
        httpClientOverride: client,
      ),
      throwsArgumentError,
    );
    expect(hits, 0);
  });

  test('rejects private non-loopback HTTP and preserves loopback and HTTPS', () {
    expect(() => CronRunsClient(host: '192.168.1.20'), throwsArgumentError);
    final loopbackClient = CronRunsClient(host: '127.0.0.1');
    final secureClient = CronRunsClient(
      host: 'dashboard.example.com',
      port: 443,
      useHttps: true,
    );
    addTearDown(loopbackClient.close);
    addTearDown(secureClient.close);

    expect(loopbackClient.baseUrl, 'http://127.0.0.1:9119');
    expect(secureClient.baseUrl, 'https://dashboard.example.com:443');
  });
}
