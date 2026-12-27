import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tls/src/certificate.dart';
import 'package:tls/src/failure.dart';
import 'package:tls/src/pem.dart';
import 'package:tls/src/system_roots.dart';

import 'support/certificates.dart';

void main() {
  final first = _pem('p256-sha512'), second = _pem('p384-sha512');

  test('a file of certificates', () {
    List<String> hosts(String file, {bool skipsDamaged = false}) => [
      for (final certificate in certificatesIn(
        utf8.encode(file),
        skipsDamaged: skipsDamaged,
      ))
        certificate.names.single.text,
    ];
    expect(hosts('Größe\n$first\r\nbetween\n$second'), _both);
    expect(hosts(first.replaceAll('\n', '\r\n')), [_both[0]]);
    expect(hosts('nothing'), isEmpty);
    final short = first.substring(0, 200);
    for (final damaged in [
      short,
      '$short\n$second',
      first.replaceFirst('MII', 'MI!'),
      first.replaceFirst('MII', 'MIJ'),
      first.replaceFirst('MII', ''),
    ]) {
      expect(() => hosts('$damaged$second'), throwsA(isA<TlsFailure>()));
      expect(hosts('$damaged\n$second', skipsDamaged: true), [
        _both[1],
        if (damaged.contains(second)) _both[1],
      ]);
    }
  });

  test('base 64 with all that it needs', _testBase64);

  test('where a system keeps its roots', () {
    final directory = Directory.systemTemp.createTempSync('tls');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = directory.path;
    File('$path/roots.pem').writeAsStringSync('$first\ndamaged\n');
    File('$path/0123abcd.0').writeAsStringSync(second);
    File('$path/copy.pem').writeAsStringSync(second);
    Directory('$path/89abcdef.0').createSync();
    List<String> hosts(Map<String, String> environment) => [
      for (final root in systemRoots(environment: environment).certificates)
        root.names.single.text,
    ];
    final between = Platform.isWindows ? ';' : ':';
    final file = {'SSL_CERT_FILE': '$path/roots.pem'};
    expect(hosts(file), [_both[0]]);
    expect(hosts({...file, 'SSL_CERT_DIR': '$path/none$between$path'}), _both);
    expect(
      () => hosts({'SSL_CERT_FILE': '$path/none'}),
      throwsUnsupportedError,
    );
  });

  test('roots that a user of Android turned off', () {
    final off = Directory.systemTemp.createTempSync();
    addTearDown(() => off.deleteSync(recursive: true));
    final roots = certificatesIn(utf8.encode('$first\n$second'));
    List<String> hosts(String directory) => [
      for (final root in withoutRefused(roots, directory))
        root.names.single.text,
    ];

    expect(hosts('${off.path}/none'), _both);
    final file = File('${off.path}/0123abcd.0')
      ..writeAsBytesSync(roots[1].bytes);
    expect(hosts(off.path), [_both[0]]);
    file.deleteSync();
    expect(hosts(off.path), _both);
  });
}

void _testBase64() {
  List<int> key(String text) => keyIn(
    utf8.encode('-----BEGIN PRIVATE KEY-----$text-----END PRIVATE KEY-----'),
  );
  expect(key(''), isEmpty);
  expect(key('Zm8='), utf8.encode('fo'));
  expect(key(' Zg\t\r\n=\n= '), utf8.encode('f'));
  for (var length = 0; length < 4; length++) {
    final bytes = [for (var i = 0; i < 256 + length; i++) i * 91 & 0xff];
    expect(key(base64.encode(bytes)), bytes);
  }
  for (final wrong in [
    // Too few characters, or too many at the end.
    ...['Z', 'Zg', 'Zg=', 'Zm8', 'Zm9v=', 'Zm9v====', '=', '====', 'Z==='],
    // Something after the end.
    ...['Zg==Zg==', 'Zg=g'],
    // Bits that belong to no byte.
    ...['Zh==', 'Zm9='],
    // Other characters, of which some have a place in URLs.
    ...['Zm-v', 'Zm_v', 'Zm9@', 'Zm9[', 'Zm9`', 'Zm9{', 'Zm9:', 'Zm9\u00c1'],
    'Zg%3D%3D',
  ]) {
    expect(() => key(wrong), throwsA(isA<TlsFailure>()), reason: wrong);
  }
}

const _both = ['p256-sha512.test', 'p384-sha512.test'];

/// The certificate [name] as a file has it.
String _pem(String name) {
  final Certificate(:bytes) = selfSigned[name]!;
  final text = base64.encode(bytes), lines = <String>[];
  for (var i = 0; i < text.length; i += 64) {
    lines.add(text.substring(i, i + 64 < text.length ? i + 64 : text.length));
  }
  return [
    '-----BEGIN CERTIFICATE-----',
    ...lines,
    '-----END CERTIFICATE-----',
  ].join('\n');
}
