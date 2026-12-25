import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tls/src/cipher_suite.dart';
import 'package:tls/src/hash.dart';
import 'package:tls/src/key_schedule.dart';
import 'package:tls/src/record.dart';
import 'package:tls/src/x25519.dart';

import 'support/records.dart';
import 'support/rfc8448.dart';
import 'support/vectors.dart';

/// Makes and reads what both sides say in RFC 8448.
void _connection() {
  const suite = CipherSuite.aes128;
  final said = Sha256()
    ..add(bytesOf(clientHello))
    ..add(bytesOf(serverHello));
  Uint8List transcript() => said.copy().close();
  final peer = Uint8List.sublistView(bytesOf(serverHello), 52, 84);
  final keys = KeySchedule(suite.hash)
    ..mix(x25519Secret(bytesOf(clientKey), peer));
  final client = keys.derive('c hs traffic', transcript());
  final server = keys.derive('s hs traffic', transcript());

  final flight = bytesOf(serverFlight);
  expect(shownBy(protectionOf(suite, server), bytesOf(serverFlightRecord)), [
    ContentType.handshake,
    ...flight,
  ]);
  final last = flight.length - 36;
  said.add(Uint8List.sublistView(flight, 0, last));
  expect(
    finishedOf(suite.hash, server, transcript()),
    flight.sublist(last + 4),
  );
  said.add(Uint8List.sublistView(flight, last));
  final finished = finishedOf(suite.hash, client, transcript());
  expect('14000020${hexOf(finished)}', clientFinished);
  final sent = protectionOf(
    suite,
    client,
  ).seal(ContentType.handshake, bytesOf(clientFinished));
  expect(hexOf(sent), clientFinishedRecord);

  keys.mix();
  final from = protectionOf(suite, keys.derive('c ap traffic', transcript()));
  final to = protectionOf(suite, keys.derive('s ap traffic', transcript()));
  expect(shownBy(to, bytesOf(ticketRecord)), [22, ...bytesOf(ticket)]);
  final text = bytesOf(clientText);
  expect(hexOf(from.seal(23, text)), clientTextRecord);
  expect(shownBy(to, bytesOf(serverTextRecord)), [23, ...text]);
  final close = Uint8List.fromList([1, 0]);
  expect(hexOf(from.seal(21, close)), clientClose);
  expect(shownBy(to, bytesOf(serverClose)), [21, ...close]);
}

void main() {
  test('the keys of TLS 1.3 are those of RFC 8448', _connection);

  test('a secret gives way to the next', () {
    final secret = Uint8List.fromList(List.filled(32, 7));
    final next = nextSecret(Sha256.new, secret);
    expect(secret, everyElement(0));
    // Computed with OpenSSL.
    expect(
      hexOf(next),
      'e4e9fd5395b1b2c12d57c49ca803ccab1944c4b7404cffb80eae7a8737708e4c',
    );
  });

  // Computed with OpenSSL, the first also known from others.
  for (final (name, hash, expected) in [
    (
      'SHA-256',
      Sha256.new,
      'e3f229ba727be17b8d122620557cd453c2aab21d07c3d495329b52d4e61edb5a'
          '6b301791e90d35c9c9a46b4e14baf9af0fa022f7077def17abfd3797c0564bab'
          '4fbc91666e9def9b97fce34f796789baa48082d122ee42c5a72e5a5110fff701'
          '87347b66',
    ),
    (
      'SHA-384',
      Sha512.sha384,
      'dd88775cd827187b67a3f7652b5c13f715791cc46e0274a6d3fb16651103defc'
          '544cd8afb68369a219bb918b8b21ddb1764af0a70339e6dec085e574',
    ),
  ]) {
    test('the keys of TLS 1.2 with $name', () {
      final result = expand12(
        hash,
        bytesOf('9bbe436ba940f017b17652849a71db35'),
        'test label',
        bytesOf('a0ba9f936cda311827a6f796ffd5198c'),
        expected.length ~/ 2,
      );
      expect(hexOf(result), expected);
    });
  }

  test('the keys of TLS 1.2 are those of NIST', _vectors);

  test('both sides of TLS 1.2 have keys of their own', () {
    for (final suite in CipherSuite.values.where((it) => it.signer != null)) {
      final key = Uint8List(48),
          one = Uint8List(32),
          other = Uint8List(32)..[0] = 1;
      final (client, server) = protections12(suite, key, one, other);
      final (same, _) = protections12(suite, key, one, other);
      final record = client.seal(23, Uint8List(10));
      expect(shownBy(same, record), [23, ...Uint8List(10)]);
      expect(server.seal(23, Uint8List(10)), isNot(record));
    }
  });
}

void _vectors() {
  var count = 0;
  for (final vector in keysOfTls12()) {
    final hash = switch (vector['hashAlg']) {
      'SHA2-256' => Sha256.new,
      'SHA2-384' => Sha512.sha384,
      _ => Sha512.new,
    };
    void check(String secret, String label, List<String> seed, String name) {
      final expected = field(vector, name);
      final result = expand12(
        hash,
        field(vector, secret),
        label,
        bytesOf([for (final part in seed) vector[part]].join()),
        expected.length,
      );
      expect(result, expected, reason: '${vector['tcId']}');
    }

    check('preMasterSecret', 'extended master secret', const [
      'sessionHash',
    ], 'masterSecret');
    check('masterSecret', 'key expansion', const [
      'serverRandom',
      'clientRandom',
    ], 'keyBlock');
    count++;
  }
  expect(count, 120);
}
