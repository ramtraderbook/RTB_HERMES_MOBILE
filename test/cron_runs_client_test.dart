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
  group('execution_outcome / delivery_outcome (Hermes 1.0.4)', () {
    test('reads a session run row verdict', () {
      final outcome = CronRunOutcome.tryParse({
        'id': 'session-1',
        'source': 'cron',
        'execution_outcome': {
          'status': 'completed',
          'delivery_outcome': 'delivered',
        },
      })!;
      expect(outcome.status, 'completed');
      expect(outcome.deliveryOutcome, 'delivered');
      expect(outcome.delivery, CronDeliveryState.delivered);
    });

    test('reads a ledger attempt row verdict', () {
      final outcome = CronRunOutcome.tryParse({
        'id': 'attempt',
        'status': 'completed',
        'delivery_outcome': 'failed',
      })!;
      expect(outcome.status, 'completed');
      expect(outcome.delivery, CronDeliveryState.failed);
    });

    test('failed execution status survives without a delivery verdict', () {
      final outcome = CronRunOutcome.tryParse({
        'execution_outcome': {'status': 'failed'},
      })!;
      expect(outcome.status, 'failed');
      expect(outcome.delivery, isNull);
    });

    test('queued counts as delivered and any other report as unconfirmed', () {
      expect(
        CronRunOutcome.deliveryStateOf('queued'),
        CronDeliveryState.delivered,
      );
      expect(
        CronRunOutcome.deliveryStateOf('suppressed'),
        CronDeliveryState.unconfirmed,
      );
      expect(CronRunOutcome.deliveryStateOf('unconfirmed'),
          CronDeliveryState.unconfirmed);
      expect(CronRunOutcome.deliveryStateOf(null), isNull);
      expect(CronRunOutcome.deliveryStateOf('  '), isNull);
    });

    test('legacy rows without either field parse to nothing', () {
      expect(CronRunOutcome.tryParse({'id': 'old', 'preview': 'x'}), isNull);
      expect(
        CronRunOutcome.tryParse({
          'execution_outcome': {'delivery_outcome': null},
        }),
        isNull,
      );
    });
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
