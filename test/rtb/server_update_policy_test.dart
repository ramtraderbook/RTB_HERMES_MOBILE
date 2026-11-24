import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/rtb/rtb_policy.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('RTB policy disables applying server updates from the app', () {
    expect(rtbAllowServerUpdateApply, isFalse);
  });

  test('applyUpdate refuses before any HTTP request', () async {
    var requests = 0;
    final client = DashboardClient(
      host: 'hermes.local',
      port: 9119,
      manualToken: 'test-token',
      httpClientOverride: MockClient((request) async {
        requests++;
        return http.Response('{"ok":true,"pid":1,"action_id":"a"}', 200);
      }),
    );
    await expectLater(client.applyUpdate(), throwsUnsupportedError);
    expect(requests, 0);
  });
}
