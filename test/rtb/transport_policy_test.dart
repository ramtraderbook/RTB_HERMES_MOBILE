// RTB transport policy (spec §5.1): HTTPS/WSS always; HTTP/WS only to the
// phone's own loopback (SSH tunnels); never LAN, tailnet or public cleartext.
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/utils/transport_privacy.dart';

void main() {
  group('TransportPrivacy.isRtbAllowed', () {
    test('TLS is always allowed', () {
      expect(
        TransportPrivacy.isRtbAllowed('https://host.example.ts.net'),
        isTrue,
      );
      expect(
        TransportPrivacy.isRtbAllowed('wss://host.example.ts.net/api/ws'),
        isTrue,
      );
    });

    test('cleartext only to 127.0.0.1/localhost (matches release NSC)', () {
      for (final url in [
        'http://127.0.0.1:9119',
        'http://localhost:9119',
        'ws://127.0.0.1:9119/api/ws',
      ]) {
        expect(TransportPrivacy.isRtbAllowed(url), isTrue, reason: url);
      }
      for (final url in ['http://127.0.0.5:8642', 'http://[::1]:9119']) {
        expect(TransportPrivacy.isRtbAllowed(url), isFalse, reason: url);
      }
    });

    test(
      'LAN, tailnet, .local, bare host and public cleartext are refused',
      () {
        for (final url in [
          'http://192.168.1.20:9119',
          'http://10.0.0.2:19119',
          'http://100.101.102.103:9120',
          'http://host.example.ts.net',
          'http://printer.local',
          'http://hermes',
          'http://example.com',
          'ws://192.168.1.20:9119/api/ws',
        ]) {
          expect(TransportPrivacy.isRtbAllowed(url), isFalse, reason: url);
        }
      },
    );

    test('requireAllowed keeps the upstream public-cleartext boundary', () {
      expect(
        () => TransportPrivacy.requireAllowed('http://example.com'),
        throwsArgumentError,
      );
      expect(
        TransportPrivacy.requireAllowed('https://example.com'),
        'https://example.com',
      );
    });
  });
}
