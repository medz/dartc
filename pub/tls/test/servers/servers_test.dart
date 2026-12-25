/// The client against servers in the Internet, which different programs run.
@Tags(['servers'])
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tls/io.dart';

const _hosts = [
  'akamai.com',
  'amazon.com',
  'apache.org',
  'apple.com',
  'baidu.com',
  'bing.com',
  'cloudflare.com',
  'example.com',
  'facebook.com',
  'github.com',
  'google.com',
  'kernel.org',
  'letsencrypt.org',
  'microsoft.com',
  'mozilla.org',
  'netflix.com',
  'nginx.org',
  'openssl.org',
  'pub.dev',
  'python.org',
  'qq.com',
  'wikipedia.org',
  'ecc256.badssl.com',
  'ecc384.badssl.com',
  'rsa2048.badssl.com',
  'rsa4096.badssl.com',
  'tls-v1-2.badssl.com:1012',
];

/// Those that nobody should trust, or talk to in their way.
const _refusals = {
  'expired.badssl.com': Alert.certificateExpired,
  'wrong.host.badssl.com': Alert.badCertificate,
  'self-signed.badssl.com': Alert.unknownCa,
  'untrusted-root.badssl.com': Alert.unknownCa,
  'cbc.badssl.com': Alert.handshakeFailure,
  'rc4.badssl.com': Alert.handshakeFailure,
  '3des.badssl.com': Alert.handshakeFailure,
  'static-rsa.badssl.com': Alert.handshakeFailure,
  'dh2048.badssl.com': Alert.handshakeFailure,
  'tls-v1-0.badssl.com:1010': Alert.handshakeFailure,
  'tls-v1-1.badssl.com:1011': Alert.handshakeFailure,
};

(String, int) _split(String place) {
  final [host, ...port] = place.split(':');
  return (host, port.isEmpty ? 443 : int.parse(port.single));
}

/// Asks for the first page. Some of these servers end the connection without a
/// word, so only HTTP tells that the answer is all there.
Future<void> _ask(String place) async {
  var version = '1.3';
  final client = HttpClient()
    ..connectionFactory = (url, _, _) => TlsSocket.startConnect(
      url.host,
      url.port,
      protocols: ['http/1.1'],
      keyLog: (line) {
        if (line.startsWith('CLIENT_RANDOM')) version = '1.2';
      },
    );
  final request = await client.getUrl(Uri.parse('https://$place/'));
  request
    ..followRedirects = false
    ..persistentConnection = false;
  final response = await request.close();
  final length = await response.fold(0, (sum, part) => sum + part.length);
  client.close(force: true);
  expect(response.statusCode, inInclusiveRange(200, 399));
  // For whoever runs this by hand.
  // ignore: avoid_print
  print('TLS $version, status ${response.statusCode}, $length bytes');
}

void main() {
  for (final place in _hosts) {
    test('$place answers', () => _ask(place));
  }
  for (final MapEntry(key: place, value: alert) in _refusals.entries) {
    test('$place is refused', () {
      final (host, port) = _split(place);
      return expectLater(
        TlsSocket.connect(host, port, timeout: const Duration(seconds: 20)),
        throwsA(isA<TlsFailure>().having((it) => it.alert, 'alert', alert)),
      );
    });
  }
}
