import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tls/src/certificate.dart';
import 'package:tls/src/der.dart';
import 'package:tls/src/failure.dart';
import 'package:tls/src/public_key.dart';
import 'package:tls/src/trust.dart';

import 'support/certificates.dart';
import 'support/der.dart';
import 'support/vectors.dart';

final _now = DateTime.utc(2027).microsecondsSinceEpoch;
final Matcher _isRefused = throwsA(isA<TlsFailure>());

void main() {
  test('signatures and keys', _testSignatures);
  test('the identifier of an algorithm', _testAlgorithms);
  test('extensions', _testExtensions);
  test('what a certificate asks for', _testDemands);
  test('a certificate is well formed', _testForm);
  test(
    'somebody may trust the certificate of a server itself',
    _testTrustInServer,
  );
  test('a server may have the name and the key of its signer', () {
    TlsFailure? judge(List<Certificate> others) =>
        judgeServer(ownServer, others, [root], host: 'server.test', now: _now);
    expect(judge([signer]), isNull);
    expect(judge([])?.alert, Alert.unknownCa);
  });
}

void _testSignatures() {
  for (final MapEntry(key: name, value: certificate) in selfSigned.entries) {
    final Certificate(:key, :algorithm, :signed, :signature) = certificate;
    final isKnown = !const {
      'pss-salt20',
      'pkcs1-sha1',
      'p521',
      'ed25519',
    }.contains(name);
    expect(key != null && algorithm != null, isKnown, reason: name);
    if (!isKnown) continue;
    expect(key!.verify(algorithm!, signed, signature), isTrue, reason: name);
    final other = Uint8List.fromList(signed)..last ^= 1;
    expect(key.verify(algorithm, other, signature), isFalse, reason: name);
    // A signature is one of its own algorithm only, and any bytes may come.
    for (final other in selfSigned.values) {
      final another = other.algorithm;
      if (other == certificate || another == null) continue;
      expect(key.verify(algorithm, signed, other.signature), isFalse);
      expect(
        key.verify(another, signed, signature),
        another.scheme == algorithm.scheme && another.hash == algorithm.hash,
      );
    }
    expect(key.verify(algorithm, signed, Uint8List(0)), isFalse);
  }
}

void _testAlgorithms() {
  SignatureAlgorithm? of(String text) => .of(bytesOf(text));
  // SHA-256 with RSA may leave out that it has no parameters.
  const rsa = '06092a864886f70d01010b';
  expect(of('300d${rsa}0500')?.scheme, SignatureScheme.pkcs1);
  expect(of('300b$rsa')?.scheme, SignatureScheme.pkcs1);
  expect(() => of('300e${rsa}050100'), _isRefused);
  expect(() => of('300f${rsa}05000500'), _isRefused);
  const curve = '06082a8648ce3d040302';
  expect(of('300a$curve')?.scheme, SignatureScheme.ecdsa);
  expect(() => of('300c${curve}0500'), _isRefused);
  // MD5 and SHA-1 with RSA, SHA-1 with a curve, and PSS with SHA-1.
  for (final weak in [
    '300d06092a864886f70d0101040500',
    '300d06092a864886f70d0101050500',
    '300906072a8648ce3d0401',
    '300d06092a864886f70d01010a3000',
  ]) {
    expect(of(weak), isNull, reason: weak);
  }
}

void _testExtensions() {
  Certificate read(List<List<int>> extensions) =>
      .new(unsigned(extensions: extensions));
  final names = sequence([
    der(0x82, [
      [97],
    ]),
  ]);
  expect(read([extension(17, names)]).names.single.text, 'a');
  final plain = Certificate(unsigned());
  expect(plain.isAuthority, isFalse);
  expect(plain.maySign && plain.maySignCertificates, isTrue);
  expect(plain.isForServers, isTrue);

  final signer = read([
    extension(15, bytesOf('03020204')),
    extension(19, bytesOf('30060101ff020103')),
  ]);
  expect(signer.isAuthority, isTrue);
  expect(signer.pathLength, 3);
  expect(signer.maySign, isFalse);
  expect(signer.maySignCertificates, isTrue);

  expect(() => read([]), _isRefused);
  expect(() => read([extension(17, names), extension(17, names)]), _isRefused);
  for (final (id, value) in [
    (15, ''),
    (17, '3000'),
    (17, '3003870101'),
    (17, '30038201ff'),
    (17, '3003890100'),
    (19, ''),
    (19, '30000500'),
    (19, '3003020180'),
    (30, '3000'),
    (32, '3000'),
    (37, '3000'),
  ]) {
    expect(
      () => read([extension(id, bytesOf(value))]),
      _isRefused,
      reason: '$id: $value',
    );
  }
}

void _testDemands() {
  bool asks(Object id, String value, {bool isCritical = true}) => Certificate(
    unsigned(
      extensions: [extension(id, bytesOf(value), isCritical: isCritical)],
    ),
  ).asksForUnknown;
  expect(asks([42], '0500'), isTrue);
  expect(asks([42], '0500', isCritical: false), isFalse);
  // Policies, with a statement, and with something else.
  expect(asks(32, '30053003 06012a'.replaceAll(' ', '')), isFalse);
  String policy(String id) =>
      '3019301706012a30123010060${id.length ~/ 2}${id}160461626364';
  expect(asks(32, policy('2b06010505070201')), isFalse);
  expect(asks(32, policy('2b06010505070203')), isTrue);
  expect(asks(32, policy('2b06010505070203'), isCritical: false), isFalse);
  expect(asks(33, '3008300606012a06012a'), isFalse);
  // Only that there must be a policy matters where any will do.
  expect(asks(36, '3003810100'), isFalse);
  expect(asks(36, '3003800100'), isTrue);
  expect(asks(36, '3003800105', isCritical: false), isTrue);
  expect(asks(54, '020100'), isFalse);
}

void _testForm() {
  expect(Certificate(unsigned()).names, isEmpty);
  final one = der(Tag.integer, [
    [1],
  ]);
  for (final wrong in [
    // Extensions are for the third version alone.
    unsigned(version: one, extensions: [extension(42, [])]),
    for (final version in [0, 3])
      unsigned(
        version: der(Tag.integer, [
          [version],
        ]),
      ),
    unsigned(rest: [5, 0]),
    unsigned(algorithm: [6, 1, 43]),
    Uint8List.fromList([...unsigned(), 0]),
    Uint8List(0),
  ]) {
    expect(() => Certificate(wrong), _isRefused);
  }
}

void _testTrustInServer() {
  for (final name in ['pss-sha256', 'p256-sha512']) {
    final certificate = selfSigned[name]!, other = selfSigned['p384-sha512']!;
    TlsFailure? judge({
      List<Certificate>? roots,
      String? host,
      DateTime? now,
    }) => judgeServer(
      certificate,
      [],
      roots ?? [other, certificate],
      host: host ?? '$name.test',
      now: now?.microsecondsSinceEpoch ?? _now,
    );
    expect(judge(), isNull);
    expect(judge(roots: [other])?.alert, Alert.unknownCa);
    expect(judge(host: 'other.test')?.alert, Alert.badCertificate);
    expect(judge(now: .utc(2026))?.alert, Alert.certificateExpired);
    expect(judge(now: .utc(2127))?.alert, Alert.certificateExpired);
    expect(judge(host: 'ä.test')?.message, contains('xn--'));
  }
}
