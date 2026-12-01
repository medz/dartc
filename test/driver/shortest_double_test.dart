@TestOn('mac-os')
@Tags(['native'])
@Timeout.factor(6)
library;

import 'dart:io';

import 'package:dartc_compiler/driver.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';
import '../support/hosts.dart';

void main() {
  test('shortest doubles agree with Dart across the binary64 range', () async {
    final dir = writeSources({'main.dart': _source});
    final source = '${dir.path}/main.dart';
    final official = await Process.run(Platform.resolvedExecutable, [source]);
    expect(official.exitCode, 0, reason: '${official.stderr}');
    final expected = (official.stdout as String).split('\n');
    for (final host in Host.all) {
      final program = '${dir.path}/numbers-${host.target.name}';
      writeProgram(
        await compileProgram(source, CompileOptions(target: host.target)),
        program,
      );
      final result = await host.run(program);
      expect(result.code, 0, reason: result.errors);
      final actual = result.output.split('\n');
      expect(actual.length, expected.length);
      for (var i = 0; i < expected.length; i++) {
        expect(actual[i], expected[i], reason: '${host.target}, sample $i');
      }
    }
  });
}

const _source = r'''
import 'dart:typed_data';

void main() {
  final word = ByteData(8);
  void sample(int bits) {
    word.setInt64(0, bits);
    final value = word.getFloat64(0);
    print('$bits ${value.toString()} ${value.toStringAsExponential()}');
  }

  var random = 918237639823;
  for (var exponent = 0; exponent <= 2047; exponent++) {
    final power = exponent << 52;
    for (final offset in [-1, 0, 1]) {
      sample(power + offset);
      sample((power + offset) ^ (1 << 63));
    }
    random ^= random << 13;
    random ^= random >>> 7;
    random ^= random << 17;
    sample(power | (random & 0xfffffffffffff));
  }
  for (var exponent = -323; exponent <= 308; exponent++) {
    word.setFloat64(0, double.parse('1e$exponent'));
    final bits = word.getInt64(0);
    for (final offset in [-1, 0, 1]) {
      sample(bits + offset);
    }
  }
}
''';
