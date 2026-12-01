@Timeout.factor(4)
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc_compiler/driver.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';
import '../support/hosts.dart';

/// Tells the build ID, which the official `dart run` does not know.
const _source = r'''
import 'dart:developer';
import 'dart:io';

void main() {
  if (const bool.fromEnvironment('readTls')) {
    try {
      SecurityContext().usePrivateKeyBytes([]);
    } on ArgumentError {}
  }
  print(NativeRuntime.buildId);
}
''';

/// The build ID that tools find in [image]: the note of ELF, or LC_UUID.
String _toldToTools(Uint8List image, {required bool isLinux}) {
  final header = isLinux
      ? [4, 0, 0, 0, 16, 0, 0, 0, 3, 0, 0, 0, 0x47, 0x4e, 0x55, 0]
      : [0x1b, 0, 0, 0, 24, 0, 0, 0];
  for (var i = 0; i + header.length + 16 <= image.length; i++) {
    var found = true;
    for (var j = 0; j < header.length && found; j++) {
      found = image[i + j] == header[j];
    }
    if (!found) continue;
    final start = i + header.length;
    return [
      for (final byte in image.sublist(start, start + 16))
        byte.toRadixString(16).padLeft(2, '0'),
    ].join();
  }
  throw StateError('No build ID.');
}

void main() {
  test('programs tell the build ID that tools find', () async {
    final directory = writeSources({'main.dart': _source});
    final path = '${directory.path}/main.dart';
    final official = await Process.run('$hostSdk/bin/dart', ['run', path]);
    expect(official.stdout, 'null\n', reason: '${official.stderr}');
    for (final host in Host.all) {
      final told = <String>{};
      for (final (collectsAlways, embedded) in [
        (false, false),
        (true, false),
        (false, true),
      ]) {
        final options = CompileOptions(
          target: host.target,
          collectsAlways: collectsAlways,
          tlsProvider: embedded ? .boringSsl : .system,
          environment: {if (embedded) 'readTls': 'true'},
        );
        final image = await compileProgram(path, options);
        expect(latin1.decode(image).contains('BoringSSL, revision '), embedded);
        final program = '${directory.path}/program';
        writeProgram(image, program);
        final run = await host.run(program);
        final reason =
            '${host.target}, collecting always: $collectsAlways, embedded TLS: $embedded';
        expect(run.code, 0, reason: '$reason\n${run.errors}');
        final id = _toldToTools(image, isLinux: host.isLinux);
        expect(run.output, '$id\n', reason: reason);
        told.add(id);
      }
      expect(
        told,
        hasLength(3),
        reason:
            'Collecting always and linking TLS each produce a different image.',
      );
    }
  }, skip: Host.missing);
}
