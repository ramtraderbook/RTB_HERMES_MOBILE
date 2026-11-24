import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/companion/data/petdex_remote_service.dart';
import 'package:hermes_android/core/screens/onboarding/connect_method_cards.dart';
import 'package:hermes_android/core/services/litert_engine.dart';
import 'package:hermes_android/core/services/official_dashboard_command.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('RTB hardening of upstream Console surfaces', () {
    test('LiteRT/OlliteRT never probes the local port', () async {
      var requests = 0;
      final client = OlliteRtClient(
        httpClient: MockClient((_) async {
          requests++;
          return http.Response('{"data":[]}', 200);
        }),
      );
      expect(await client.ping(), isFalse);
      expect(await client.listModels(), isEmpty);
      final snap = await client.snapshot();
      expect(snap.status, OlliteRtStatus.unreachable);
      expect(requests, 0);
    });

    test('Petdex remote performs no request', () async {
      var requests = 0;
      final service = PetdexRemoteService(
        client: MockClient((_) async {
          requests++;
          return http.Response('{"pets":[]}', 200);
        }),
      );
      await expectLater(
        service.fetchManifest(),
        throwsA(isA<PetdexRemoteException>()),
      );
      expect(requests, 0);
    });

    test('Nous Cloud is not offered as a connection way', () {
      expect(ConnectWayCards.order, isNot(contains(ConnectWay.nous)));
      expect(ConnectWayCards.order, contains(ConnectWay.manual));
    });

    test('Dashboard guidance never binds all interfaces', () {
      expect(kOfficialDashboardCommand, isNot(contains('0.0.0.0')));
      expect(kOfficialDashboardCommand, startsWith('hermes dashboard'));
    });
  });
}
