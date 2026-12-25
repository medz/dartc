/// The client against servers in the Internet, which different programs run.
@Tags(['servers'])
library;

import 'dart:convert';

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
  'sha384.badssl.com',
  'sha512.badssl.com',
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
  'tls-v1-0.badssl.com:1010': Alert.protocolVersion,
  'tls-v1-1.badssl.com:1011': Alert.protocolVersion,
};

Future<TlsSocket> _connect(String place, {void Function(String)? keyLog}) {
  final [host, ...port] = place.split(':');
  return TlsSocket.connect(
    host,
    port.isEmpty ? 443 : int.parse(port.single),
    protocols: ['http/1.1'],
    keyLog: keyLog,
    timeout: const Duration(seconds: 20),
  );
}

void main() {
  for (final place in _hosts) {
    test('$place answers', () async {
      var version = '1.3';
      final client = await _connect(
        place,
        keyLog: (line) {
          if (line.startsWith('CLIENT_RANDOM')) version = '1.2';
        },
      );
      final host = place.split(':').first;
      client.write(
        'GET / HTTP/1.1\r\nHost: $host\r\n'
        'User-Agent: test\r\nConnection: close\r\n\r\n',
      );
      final answer = await latin1.decodeStream(client);
      client.destroy();
      expect(answer, startsWith('HTTP/1.1 '));
      printOnFailure(answer);
      final status = answer.split('\r\n').first;
      // For whoever runs this by hand.
      // ignore: avoid_print
      print('TLS $version, ${answer.length} bytes, $status');
    });
  }
  for (final MapEntry(key: place, value: alert) in _refusals.entries) {
    test('$place is refused', () {
      return expectLater(
        _connect(place),
        throwsA(isA<TlsFailure>().having((it) => it.alert, 'alert', alert)),
      );
    });
  }
}
