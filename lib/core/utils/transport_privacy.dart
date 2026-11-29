import 'dart:async';

import 'package:http/http.dart' as http;

import '../../rtb/rtb_policy.dart';

/// Follow only same-origin HTTPS GET redirects, retaining caller headers.
/// [maxRedirects] must be between 0 and 5 inclusive, or an ArgumentError is
/// thrown before sending. [deadline], if supplied, prevents sends at or after
/// that instant; callers should also apply a timeout to the returned future.
Future<http.Response> getSameOriginRedirects(
  http.Client client,
  Uri origin, {
  Map<String, String>? headers,
  int maxRedirects = 5,
  DateTime? deadline,
  DateTime Function()? now,
  bool Function()? expired,
  bool Function()? cancelled,
}) async {
  if (maxRedirects < 0 || maxRedirects > 5) {
    throw ArgumentError.value(maxRedirects, 'maxRedirects', 'Must be 0..5');
  }
  final clock = now ?? DateTime.now;
  var current = origin;
  for (var redirects = 0; ; redirects++) {
    if (cancelled?.call() == true) {
      throw StateError('Redirect cancelled');
    }
    if (expired?.call() == true ||
        (deadline != null && !clock().isBefore(deadline))) {
      throw TimeoutException('Redirect deadline expired');
    }
    final request = http.Request('GET', current)..followRedirects = false;
    if (headers != null) request.headers.addAll(headers);
    final response = await http.Response.fromStream(await client.send(request));
    if (origin.scheme != 'https' ||
        redirects >= maxRedirects ||
        !const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
      return response;
    }
    final location = response.headers['location']?.trim();
    if (location == null || location.isEmpty) return response;
    final Uri next;
    try {
      next = current.resolve(location);
    } on FormatException {
      return response;
    }
    if (next.scheme != 'https' ||
        next.host != origin.host ||
        next.port != origin.port ||
        next.userInfo.isNotEmpty) {
      return response;
    }
    current = next;
  }
}

/// Clasificación de privacidad de transporte para la URL de un servidor
/// Hermes (gateway o dashboard), usada para avisar al usuario cuando una
/// conexión viajaría en claro (sin TLS) fuera de una red que controla.
///
/// Classification is not permission to connect. RTB applies the stricter
/// policy through [TransportPrivacy.requireAllowed] and the Android release
/// network security configuration.
enum TransportPrivacyClass {
  /// https:// o wss://: el transporte está cifrado, sin más que avisar.
  secure,

  /// http:// o ws:// hacia un host de red privada (loopback, LAN, CGNAT de
  /// Tailscale o `*.ts.net`). Cleartext pero dentro de una red que el
  /// usuario controla.
  privateCleartext,

  /// http:// o ws:// hacia cualquier otro host (dominio o IP pública). El
  /// token y las conversaciones viajarían en claro por una red no confiable.
  publicCleartext,
}

/// Helper puro (sin estado, sin I/O) para clasificar la privacidad de
/// transporte de una URL de servidor tal como la escribe el usuario.
class TransportPrivacy {
  const TransportPrivacy._();

  /// Clasifica [url] según su esquema y, si es cleartext, según si el host
  /// es de red privada o público.
  ///
  /// Acepta URLs sin esquema (p.ej. `192.0.2.5:8642`): se asume `http://`
  /// como la app hace al normalizar (ver `SavedConnection.normalizeHostAndPort`).
  /// URLs vacías o irreconocibles devuelven [TransportPrivacyClass.secure]
  /// (no hay host que avisar todavía).
  static TransportPrivacyClass classify(String url) {
    var raw = url.trim();
    if (raw.isEmpty) return TransportPrivacyClass.secure;

    if (raw.startsWith('//')) {
      raw = 'http:$raw';
    } else if (!raw.contains('://')) {
      // Host IPv6 sin corchetes (p.ej. "::1" o "::1:8642" no es ambiguo,
      // pero para simplificar detectamos "más de un ':'" como IPv6 literal
      // y lo entrecomillamos para que Uri.parse lo acepte).
      if (!raw.startsWith('[') && ':'.allMatches(raw).length > 1) {
        raw = '[$raw]';
      }
      raw = 'http://$raw';
    }

    final uri = Uri.tryParse(raw);
    if (uri == null || uri.host.isEmpty) return TransportPrivacyClass.secure;

    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'https' || scheme == 'wss') {
      return TransportPrivacyClass.secure;
    }
    return _isPrivateHost(uri.host)
        ? TransportPrivacyClass.privateCleartext
        : TransportPrivacyClass.publicCleartext;
  }

  /// Applies the same RTB policy at the network boundary as at address
  /// entry. Existing saved addresses and independently configured providers
  /// must not rely on setup or on Android to reject cleartext.
  static String requireAllowed(String url) {
    requireNotPublicCleartext(url);
    if (!isRtbAllowed(url)) {
      throw ArgumentError('RTB requires HTTPS/WSS outside device loopback.');
    }
    return url;
  }

  /// Keep the historical constructor error for public cleartext while allowing
  /// a client to hold saved LAN metadata for display and repair. This is not
  /// a network authorization; sends must use [requireAllowed].
  static String requireNotPublicCleartext(String url) {
    if (classify(url) == TransportPrivacyClass.publicCleartext) {
      throw ArgumentError(
        'HTTP/WS público bloqueado: configura HTTPS/WSS. HTTP/WS solo está permitido en el loopback del dispositivo (localhost / 127.0.0.1).',
      );
    }
    return url;
  }

  /// RTB transport policy (spec §5.1): HTTPS/WSS always; HTTP/WS only to the
  /// phone's own loopback (an SSH tunnel, already encrypted by SSH) unless
  /// [rtbAllowCleartext] is switched on, and never to a public host.
  static bool isRtbAllowed(String url) {
    final c = classify(url);
    if (c == TransportPrivacyClass.secure) return true;
    if (c == TransportPrivacyClass.publicCleartext) return false;
    return rtbAllowCleartext || isLoopback(url);
  }

  /// True when the URL's host is 127.0.0.1 or localhost: exactly the hosts the
  /// release network security config lets through in cleartext (SSH tunnels
  /// bind 127.0.0.1).
  static bool isLoopback(String url) {
    var raw = url.trim();
    if (raw.startsWith('//')) {
      raw = 'http:$raw';
    } else if (!raw.contains('://')) {
      raw = 'http://$raw';
    }
    final host = (Uri.tryParse(raw)?.host ?? '').toLowerCase();
    return host == 'localhost' || host == '127.0.0.1';
  }

  /// Whether credentials may be sent to [url] with nobody at the keyboard (a
  /// push that reads a transcript, a pairing code fetched in the background).
  /// The app can be open on any Wi-Fi when that happens, so "private address"
  /// is not enough: a rogue network answers for a LAN IP, a `.local` name or
  /// a bare host name just as well. Only a path nobody on the local network
  /// can read qualifies: TLS, loopback, or a Tailscale address/name while a
  /// VPN interface is up ([overlayActive]; the tunnel is WireGuard).
  static bool isEncryptedPath(String url, {bool overlayActive = false}) {
    var raw = url.trim();
    if (raw.isEmpty) return false;
    if (!raw.contains('://')) {
      if (!raw.startsWith('[') && ':'.allMatches(raw).length > 1) {
        raw = '[$raw]';
      }
      raw = 'http://$raw';
    }
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.host.isEmpty) return false;
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'https' || scheme == 'wss') return true;
    if (scheme != 'http' && scheme != 'ws') return false;
    final h = uri.host.toLowerCase();
    if (h == 'localhost' || h == '::1') return true;
    final octets = _ipv4Octets(h);
    if (octets != null && octets[0] == 127) return true;
    if (!overlayActive) return false;
    if (h.endsWith('.ts.net')) return true;
    return octets != null &&
        octets[0] == 100 &&
        octets[1] >= 64 &&
        octets[1] <= 127;
  }

  /// True si [host] pertenece a una red que el usuario controla directamente:
  /// loopback, LAN privada (RFC 1918), CGNAT de Tailscale (100.64.0.0/10),
  /// MagicDNS de Tailscale (`*.ts.net`) o `localhost`/`*.local`.
  static bool _isPrivateHost(String host) {
    final h = host.toLowerCase();
    if (h.isEmpty) return false;
    if (h == 'localhost' || h.endsWith('.local')) return true;
    if (h.endsWith('.ts.net')) return true;
    if (!h.contains('.') || h.endsWith('.test') || h.endsWith('.example')) {
      return true;
    }
    if (h == '::1') return true;

    final octets = _ipv4Octets(h);
    if (octets == null) return false;
    final a = octets[0];
    final b = octets[1];
    if (a == 127) return true; // loopback 127.0.0.0/8
    if (a == 10) return true; // LAN 10.0.0.0/8
    if (a == 172 && b >= 16 && b <= 31) return true; // LAN 172.16.0.0/12
    if (a == 192 && b == 168) return true; // LAN 192.168.0.0/16
    if (a == 100 && b >= 64 && b <= 127) {
      return true; // CGNAT/Tailscale 100.64.0.0/10
    }
    return false;
  }

  static final RegExp _octet = RegExp(r'^(0|[1-9][0-9]{0,2})$');

  /// Devuelve los 4 octetos de [host] si es una IPv4 literal, o null.
  ///
  /// Only canonical decimal octets: `0127.0.0.1` (octal to some resolvers),
  /// `0x7f.0.0.1` or `+1.0.0.1` are not read as an address at all.
  static List<int>? _ipv4Octets(String host) {
    final parts = host.split('.');
    if (parts.length != 4) return null;
    final octets = <int>[];
    for (final p in parts) {
      if (!_octet.hasMatch(p)) return null;
      final n = int.tryParse(p);
      if (n == null || n < 0 || n > 255) return null;
      octets.add(n);
    }
    return octets;
  }
}
