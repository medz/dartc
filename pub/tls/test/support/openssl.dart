/// Keys and certificates that the command `openssl` makes.
library;

import 'dart:io';

import 'package:test/test.dart';

/// The host that the certificates are for.
const hostName = 'server.test';

/// Where the keys and certificates of the servers are.
late final Directory files;

/// How to make a key, by its name.
const keys = {
  'p256': ['ec', '-pkeyopt', 'ec_paramgen_curve:P-256'],
  'p384': ['ec', '-pkeyopt', 'ec_paramgen_curve:P-384'],
  'rsa': ['rsa:2048'],
};

String fileOf(String key, String kind) => '${files.path}/$key.$kind';

Future<void> makeKeys() async {
  files = await Directory.systemTemp.createTemp('tls');
  for (final MapEntry(key: name, value: kind) in keys.entries) {
    final result = await Process.run('openssl', [
      ...['req', '-x509', '-nodes', '-days', '2', '-newkey', ...kind],
      ...['-subj', '/CN=$name', '-addext', 'subjectAltName=DNS:$hostName'],
      ...['-keyout', fileOf(name, 'key'), '-out', fileOf(name, 'pem')],
    ]);
    if (result.exitCode != 0) fail('${result.stderr}');
  }
}
