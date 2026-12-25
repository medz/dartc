/// Tests that arithmetic written in plain Dart becomes the instructions that
/// processors have for it. ARCHITECTURE.md lists which.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';

import 'support/compile.dart';
import 'support/maps.dart';

/// The upper word of a product in the ways that public code has it, and as
/// `package:tls` does. A library exports each.
const _products = '''
import 'dart:ffi';
import 'package:dartc/interop.dart';
import 'package:tls/src/multiply_high.dart';

typedef _Word = Int64 Function(Int64, Int64);

@Export<_Word>(symbol: 'of_package')
int ofPackage(int a, int b) => multiplyHigh(a, b);

@Export<_Word>(symbol: 'in_columns')
int inColumns(int a, int b) {
  final low = a & 0xffffffff, high = a >>> 32;
  final otherLow = b & 0xffffffff, otherHigh = b >>> 32;
  final p0 = low * otherLow, p1 = low * otherHigh, p2 = high * otherLow;
  final carry = (p0 >>> 32) + (p1 & 0xffffffff) + (p2 & 0xffffffff);
  return high * otherHigh + (p1 >>> 32) + (p2 >>> 32) + (carry >>> 32);
}

@Export<_Word>(symbol: 'with_signs')
int withSigns(int a, int b) {
  final u0 = a & 0xffffffff, u1 = a >> 32;
  final v0 = b & 0xffffffff, v1 = b >> 32;
  final t = u1 * v0 + ((u0 * v0) >>> 32);
  final w1 = (t & 0xffffffff) + u0 * v1;
  return u1 * v1 + (t >> 32) + (w1 >> 32);
}
''';

/// How often the instructions in [code] multiply.
int _multiplications(Uint8List code, Target target) {
  if (target == Target.linuxX64) {
    final text = [
      for (final byte in code) byte.toRadixString(16).padLeft(2, '0'),
    ].join(' ');
    // MUL and IMUL of one operand, and IMUL of two.
    return RegExp('4[89a-f] f7 e|0f af').allMatches(text).length;
  }
  final words = ByteData.sublistView(code);
  return [
    for (var at = 0; at < code.length; at += 4)
      // MADD and MSUB, UMULH and SMULH.
      if (words.getUint32(at, .little) & 0xff000000 == 0x9b000000) at,
  ].length;
}

void main() {
  late Directory work;
  // Where the packages of the checkout resolve.
  setUp(() {
    Directory('build').createSync();
    work = Directory('build').createTempSync('instructions-').absolute;
  });
  tearDown(() => work.deleteSync(recursive: true));

  for (final target in const [Target.linuxX64, Target.linuxArm64]) {
    test('the upper word of a product is one on ${target.label}', () async {
      final source = File('${work.path}/main.dart')
        ..writeAsStringSync(_products);
      final output = '${work.path}/built';
      await writeMap([
        source.path,
        '--target=${target.label}',
        '--kind=shared',
        '-o',
        output,
      ]);
      final file = File(output).readAsBytesSync();
      final found = {
        for (final row in File('$output.map').readAsLinesSync().skip(1))
          if (row.split('\t')
              case [final offset, final bytes, _, final library, final name, _]
              when library == '${source.uri}' && !name.contains('main'))
            name: _multiplications(
              Uint8List.sublistView(
                file,
                int.parse(offset),
                int.parse(offset) + int.parse(bytes),
              ),
              target,
            ),
      };
      expect(found.values, everyElement(1), reason: '$found');
      expect(found.keys.join(' '), contains('withSigns'));
    });
  }
}
