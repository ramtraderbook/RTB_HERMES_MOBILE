// SPDX-License-Identifier: GPL-3.0-only
// SPDX-FileCopyrightText: Copyright (c) 2026 XPeta Lab

const _credentialKeys = {
  'ticket',
  'token',
  'access_token',
  'refresh_token',
  'session_token',
  'auth_token',
  'id_token',
  'oauth_token',
  'api_key',
  'apikey',
  'key',
  'password',
  'code',
  'client_secret',
  'secret',
  'sig',
  'signature',
  'x-amz-signature',
};

final _logWord = RegExp(r'[^\s<>"]+');
final _parameterPair = RegExp(r'(^|&)([^&=]+)=[^&]+');

/// Masks credentials in URL queries, fragment queries and key=value fragments,
/// including scheme-less paths and URLs embedded in exception messages.
/// Do not use the result to send a request. Only decode parameter names for
/// matching, preserving order, duplicates, escaping and plain fragments.
String sanitizeUrlForLog(String text) {
  if (!text.contains('?') && !text.contains('#')) return text;
  return text.replaceAllMapped(_logWord, (match) {
    final word = match[0]!;
    final fragment = word.indexOf('#');
    final address = fragment < 0 ? word : word.substring(0, fragment);
    final query = address.indexOf('?');
    final cleanAddress = query < 0
        ? address
        : '${address.substring(0, query + 1)}'
              '${_maskParameterValues(address.substring(query + 1))}';
    if (fragment < 0) return cleanAddress;
    final anchor = word.substring(fragment + 1);
    final anchorQuery = anchor.indexOf('?');
    if (anchorQuery >= 0) {
      final route = anchor.substring(0, anchorQuery);
      // A question mark in a bare parameter value is not a route delimiter.
      if (!route.contains('=') && !route.contains('&')) {
        return '$cleanAddress#$route?'
            '${_maskParameterValues(anchor.substring(anchorQuery + 1))}';
      }
    }
    return '$cleanAddress#${_maskParameterValues(anchor)}';
  });
}

String _maskParameterValues(String parameters) => parameters.replaceAllMapped(
  _parameterPair,
  (pair) {
    final name = pair[2]!;
    String decoded;
    try {
      decoded = Uri.decodeQueryComponent(name).toLowerCase();
    } on FormatException {
      return pair[0]!;
    } on ArgumentError {
      return pair[0]!;
    }
    return _credentialKeys.contains(decoded) ? '${pair[1]}$name=***' : pair[0]!;
  },
);
