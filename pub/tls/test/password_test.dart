import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tls/src/ber.dart';
import 'package:tls/src/block_cipher.dart';
import 'package:tls/src/der.dart';
import 'package:tls/src/failure.dart';
import 'package:tls/src/identity.dart';
import 'package:tls/src/md5.dart';
import 'package:tls/src/password.dart';
import 'package:tls/src/pem.dart';
import 'package:tls/src/pkcs12.dart';

import 'support/vectors.dart';

final Matcher _fails = throwsA(isA<TlsFailure>());

void main() {
  final files = _Files(Directory.systemTemp.createTempSync('tls-password-'));
  tearDownAll(() => files._work.deleteSync(recursive: true));
  test('MD5', _testMd5);
  _testCiphers(files);
  group('a private key that is encrypted', () => _testKeys(files));
  _testBundles();
  test('a bundle of a chain in any order', () => _testChain(files));
  test('a chain with a new key of its root', () => _testNewKey(files));
  test('values without a length at the start', _testBer);
}

/// What makes OpenSSL know its old ciphers. Version 1.1 always does.
final _legacy =
    '${Process.runSync('openssl', ['version']).stdout}'.startsWith('OpenSSL 1.')
    ? ''
    : ' -provider default -provider legacy';

/// Where the command `openssl` works.
final class _Files(final Directory _work) {
  Uint8List openssl(String arguments) {
    final run = Process.runSync(
      'openssl',
      arguments.split(' '),
      workingDirectory: _work.path,
      stdoutEncoding: null,
    );
    expect(run.exitCode, 0, reason: '$arguments: ${run.stderr}');
    return Uint8List.fromList(run.stdout as List<int>);
  }

  Uint8List read(String name) => File('${_work.path}/$name').readAsBytesSync();
  void write(String name, List<int> bytes) =>
      File('${_work.path}/$name').writeAsBytesSync(bytes);
}

void _testMd5() {
  // RFC 1321, A.5.
  for (final (text, digest) in [
    ('', 'd41d8cd98f00b204e9800998ecf8427e'),
    ('abc', '900150983cd24fb0d6963f7d28e17f72'),
    ('1234567890' * 8, '57edf4a22be3c955ac49da2e2107b67a'),
  ]) {
    expect(hexOf(md5(ascii.encode(text))), digest);
  }
}

void _testCiphers(_Files files) {
  final _Files(:openssl, :write) = files;
  for (final (name, size, first, make) in [
    ('aes-128-cbc', 16, 16, Aes.new as BlockCipher Function(Uint8List)),
    ('aes-192-cbc', 24, 16, Aes.new),
    ('aes-256-cbc', 32, 16, Aes.new),
    ('des-cbc', 8, 8, Des.new),
    ('des-ede3-cbc', 24, 8, Des.new),
    ('rc2-40-cbc', 5, 8, WeakRc2.new),
  ]) {
    test('$name takes back what OpenSSL did', () {
      final random = Random(1);
      Uint8List some(int count) => Uint8List.fromList([
        for (var i = 0; i < count; i++) random.nextInt(256),
      ]);
      for (final length in [0, 1, first - 1, first, 100, 5000]) {
        final key = some(size), block = some(first), text = some(length);
        write('text', text);
        final data = openssl(
          'enc -$name$_legacy -in text '
          '-K ${hexOf(key)} -iv ${hexOf(block)}',
        );
        expect(make(key).decrypt(data, block), text);
        // Neither half a block nor another end.
        final cut = Uint8List.sublistView(data, 0, data.length - 1);
        expect(make(key).decrypt(cut, block), isNull);
        final other = Uint8List.fromList(key)..[1] ^= 4;
        expect(make(other).decrypt(data, block), isNot(text));
      }
    });
  }
}

void _testKeys(_Files files) {
  final _Files(:openssl, :write) = files;
  late final Uint8List key;
  setUpAll(() {
    // Windows would change such letters in an argument.
    write('plain', utf8.encode('secret'));
    write('other', utf8.encode('größer'));
    openssl('genrsa -out key.pem 2048');
    key = openssl('pkcs8 -topk8 -nocrypt -in key.pem -outform DER');
  });

  void check(String protected, List<int> Function() plain) {
    expect(keyIn(utf8.encode(protected), 'größer'), plain());
    expect(() => keyIn(utf8.encode(protected), 'grosser'), _fails);
    expect(() => keyIn(utf8.encode(protected)), _fails);
  }

  for (final how in [
    for (final cipher in ['aes-128-cbc', 'aes-192-cbc', 'aes-256-cbc', 'des3'])
      '-v2 $cipher',
    for (final digest in ['SHA1', 'SHA384', 'SHA512'])
      '-v2 aes-256-cbc -v2prf hmacWith$digest',
    '-v1 PBE-MD5-DES',
    '-v1 PBE-SHA1-DES',
    '-v1 PBE-SHA1-3DES',
    '-v1 PBE-SHA1-RC2-40',
  ]) {
    // OpenSSL writes a password for PKCS #12 in another way.
    final password = how.contains('SHA1-3DES') || how.contains('RC2')
        ? null
        : 'größer';
    test('by PKCS #8 with $how', () {
      final text = openssl(
        'pkcs8 -topk8 -in key.pem$_legacy $how '
        '-passout file:${password == null ? 'plain' : 'other'}',
      );
      if (password != null) return check(utf8.decode(text), () => key);
      expect(keyIn(text, 'secret'), key);
      expect(() => keyIn(text, 'Secret'), _fails);
    });
  }

  for (final cipher in ['aes128', 'aes192', 'aes256', 'des', 'des3']) {
    test('by old files of OpenSSL with $cipher', () {
      final text = openssl(
        'pkey -in key.pem$_legacy -traditional '
        '-$cipher -passout file:other',
      );
      final plain = openssl('pkey -in key.pem -traditional -outform DER');
      check(utf8.decode(text), () => plain);
      check(utf8.decode(text).replaceAll('\n', '\r\n'), () => plain);
    });
  }
  _testOtherKeys(files);
}

/// What is not read, or only up to a limit.
void _testOtherKeys(_Files files) {
  test('with other lengths than those of its cipher', () {
    // This has the first block of DES.
    expect(
      () => Password('').openOld('AES-128-CBC,0011223344556677', Uint8List(16)),
      throwsA(same(malformed)),
    );
  });

  test('so often that it takes minutes', () {
    DerReader number(List<int> bytes) =>
        DerReader(Uint8List.fromList([2, bytes.length, ...bytes]));
    expect(Password.roundsIn(number([0, 0x98, 0x96, 0x80])), 10000000);
    expect(() => Password.roundsIn(number([0, 0x98, 0x96, 0x81])), _fails);
    expect(() => Password.roundsIn(number([1, ...Uint8List(8)])), _fails);
  });

  test('in a way that is not known', () {
    final text = files.openssl(
      'pkcs8 -topk8 -in key.pem -v2 aria-128-cbc -passout pass:secret',
    );
    expect(
      () => keyIn(text, 'secret'),
      throwsA(
        isA<TlsFailure>().having(
          (failure) => failure.message,
          'message',
          contains('not known'),
        ),
      ),
    );
  });
}

void _testBundles() {
  for (final (name, password, digest) in [
    (
      'empty_password',
      '',
      '87bdc250e0e563b69640d7c1252304cb235b572d57360e0814045b65a903fd9a',
    ),
    (
      'empty_password_ber',
      '',
      '386c6927a06a4f79fe464c60ac83904514c08d1dc2ae763793a58682b117d4d4',
    ),
    (
      'no_encryption',
      'foo',
      'e9f563c373e0797ce9116439fc151231549a49bd7e9793827eb0a8775c7f461b',
    ),
    (
      'nss',
      'foo',
      '4de8f46b35d21ead6f1b3963df670b6d4bbe67151bfbd9517349138d461bba97',
    ),
    (
      'null_password',
      '',
      'a974613812dcfa9fa675a3f6aee51b43a85d48f54f8857efe18d93fc069a316d',
    ),
    (
      'openssl',
      'foo',
      'f6fa5696afbd887b4fc7ce6de2226af98df6e4d2fbc5df860b527c338ef4dbd2',
    ),
    (
      'pbes2_sha1',
      'foo',
      '99f3d485dc5902f99de8ebc57882023d98e6679158955080a0f19688c0d81512',
    ),
    (
      'pbes2_sha256',
      'foo',
      'c447196550d1e4af613e5f7c535dd22646c1bde478c86b65532739766cf26e99',
    ),
    (
      'unicode_password',
      'Hello, 世界',
      'ece8a96d4bb5d3d38433d3fc88e5fc40a1c46a3b972799e1388185bed8993982',
    ),
    (
      'windows',
      'foo',
      '20ebfbef30e04befbf58b502ca38e18c9b486ab7d44825ce1298558e557088d4',
    ),
  ]) {
    test('the bundle $name', () {
      final file = bundle(name, digest);
      final identity = TlsIdentity.pkcs12(file, password: password);
      expect(identity.certificates, hasLength(1));
      expect(() => Pkcs12.read(file, 'other'), _fails);
      final random = Random(1);
      for (var i = 0; i < 100; i++) {
        final damaged = Uint8List.fromList(file)
          ..[random.nextInt(file.length)] ^= 1 << random.nextInt(8);
        final end = i.isEven ? file.length : random.nextInt(file.length);
        try {
          Pkcs12.read(Uint8List.sublistView(damaged, 0, end), password);
        } on TlsFailure {
          // That is what it should be.
        }
      }
    });
  }
}

void _testChain(_Files files) {
  final _Files(:openssl, :read, :write) = files;
  void run(String arguments) => openssl(arguments);
  run(
    'req -x509 -newkey rsa:2048 -nodes -keyout ca.key -out ca.pem -subj /CN=CA',
  );
  for (final (name, by) in [('middle', 'ca'), ('own', 'middle')]) {
    run(
      'req -newkey rsa:2048 -nodes -keyout $name.key -out $name.csr -subj /CN=$name',
    );
    run(
      'x509 -req -in $name.csr -CA $by.pem -CAkey $by.key -CAcreateserial '
      '-out $name.pem',
    );
  }
  write('others.pem', [...read('ca.pem'), ...read('middle.pem')]);
  for (final how in [
    '',
    ' -macalg SHA512 -noiter -nomaciter',
    ' -macalg SHA384 -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-RC2-40',
    ' -nomac',
  ]) {
    run(
      'pkcs12 -export -in own.pem -inkey own.key -certfile others.pem -out '
      'own.p12 -passout pass:secret$_legacy$how',
    );
    final identity = TlsIdentity.pkcs12(read('own.p12'), password: 'secret');
    expect(identity.certificates, [
      for (final name in ['own', 'middle', 'ca'])
        certificatesIn(read('$name.pem')).single.bytes,
    ]);
    expect(
      () => TlsIdentity.pkcs12(read('own.p12'), password: 'Secret'),
      _fails,
    );
  }
  run('pkcs12 -export -nokeys -in own.pem -out none.p12 -passout pass:secret');
  expect(Pkcs12.read(read('none.p12'), 'secret').certificates, hasLength(1));
  expect(
    () => TlsIdentity.pkcs12(read('none.p12'), password: 'secret'),
    _fails,
  );
}

/// The old key of a root signed the new one, so both have the same names.
void _testNewKey(_Files files) {
  final _Files(:openssl, :read) = files;
  void run(String arguments) => openssl(arguments);
  run(
    'req -x509 -newkey rsa:2048 -nodes -keyout old.key -out old.pem '
    '-subj /CN=Root',
  );
  for (final (name, subject, by) in [
    ('new', 'Root', 'old'),
    ('signed', 'signed', 'new'),
    ('unrelated', 'Root', 'signed'),
  ]) {
    run(
      'req -newkey rsa:2048 -nodes -keyout $name.key -out $name.csr '
      '-subj /CN=$subject',
    );
    run(
      'x509 -req -in $name.csr -CA $by.pem -CAkey $by.key -CAcreateserial '
      '-out $name.pem',
    );
  }
  final [signed, first, old, unrelated] = [
    for (final name in ['signed', 'new', 'old', 'unrelated'])
      certificatesIn(read('$name.pem')).single.bytes,
  ];
  expect(
    TlsIdentity.der([
      unrelated,
      old,
      first,
      signed,
    ], keyIn(read('signed.key'))).certificates,
    [signed, first, old],
  );
}

void _testBer() {
  String? written(String text) {
    try {
      return hexOf(derOf(bytesOf(text)));
    } on TlsFailure {
      return null;
    }
  }

  expect(written('3003020105'), '3003020105');
  expect(written('30810302010500'.substring(0, 12)), '3003020105');
  expect(written('30800201050000'), '3003020105');
  expect(written('3080308002010500000000'), '30053003020105');
  expect(written('248004010124030401020000'), '04020102');
  expect(written('2405040101040102'.replaceFirst('2405', '2406')), '04020102');
  expect(written('308004023080${'0000'}'), '300404023080');
  expect(written('0482000100'), '040100');
  for (final damaged in [
    '',
    '30',
    '3003',
    '300302010500',
    '308002010500',
    '0480010000',
    '24030201050',
    '2403020105',
    '3002020105',
    '1f0100',
    '3080' * 40 + '0000' * 40,
    '0488ffffffffffffffff00',
  ]) {
    expect(written(damaged.length.isOdd ? '${damaged}0' : damaged), isNull);
  }
}
