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

/// The upper word of a sum of two numbers with 128 bits, by what the lower one
/// carries: in terms of bits, from words turned so that the order of ints is
/// theirs without signs, and with a branch.
const _sums = '''
import 'dart:ffi';
import 'package:dartc/interop.dart';

typedef _Upper = Int64 Function(Int64, Int64, Int64, Int64);

const _lowest = -0x8000000000000000;

@Export<_Upper>(symbol: 'by_bits')
int byBits(int a, int b, int c, int d) {
  final low = a + c;
  return b + d + (((a & c) | ((a | c) & ~low)) >>> 63);
}

@Export<_Upper>(symbol: 'by_order')
int byOrder(int a, int b, int c, int d) {
  final low = a + c;
  return b + d + (low ^ _lowest < a ^ _lowest ? 1 : 0);
}

@Export<_Upper>(symbol: 'by_branch')
int byBranch(int a, int b, int c, int d) {
  final low = a + c;
  var high = b + d;
  if (low + _lowest < c + _lowest) high++;
  return high;
}
''';

/// How often the instructions in [code] multiply.
int _multiplications(Uint8List code, Target target) => target == Target.linuxX64
    // MUL and IMUL of one operand, and IMUL of two.
    ? RegExp('4[89a-f] f7 e|0f af').allMatches(_text(code)).length
    // MADD and MSUB, UMULH and SMULH.
    : _words(code).where((w) => w & 0xff000000 == 0x9b000000).length;

/// How often the instructions in [code] add a carry.
int _carries(Uint8List code, Target target) => target == Target.linuxX64
    // ADC of zero or a register.
    ? RegExp('4[89a-f] (83 d. 00|1[13])').allMatches(_text(code)).length
    // CINC and ADC.
    : _words(code)
          .where(
            (w) => w & 0xffe00c00 == 0x9a800400 || w & 0xffe0fc00 == 0x9a000000,
          )
          .length;

String _text(Uint8List code) =>
    [for (final byte in code) byte.toRadixString(16).padLeft(2, '0')].join(' ');

List<int> _words(Uint8List code) {
  final words = ByteData.sublistView(code);
  return [
    for (var at = 0; at < code.length; at += 4) words.getUint32(at, .little),
  ];
}

void main() {
  late Directory work;
  // Where the packages of the checkout resolve.
  setUp(() {
    Directory('build').createSync();
    work = Directory('build').createTempSync('instructions-').absolute;
  });
  tearDown(() => work.deleteSync(recursive: true));

  /// What [count] tells of the code of each function that [text] exports.
  Future<Map<String, int>> counted(
    String text,
    Target target,
    int Function(Uint8List code, Target target) count,
  ) async {
    final source = File('${work.path}/main.dart')..writeAsStringSync(text);
    final output = '${work.path}/built';
    await writeMap([
      source.path,
      '--target=${target.label}',
      '--kind=shared',
      '-o',
      output,
    ]);
    final file = File(output).readAsBytesSync();
    return {
      for (final row in File('$output.map').readAsLinesSync().skip(1))
        if (row.split('\t')
            case [final offset, final bytes, _, final library, final name, _]
            when library == '${source.uri}' && !name.contains('main'))
          name: count(
            Uint8List.sublistView(
              file,
              int.parse(offset),
              int.parse(offset) + int.parse(bytes),
            ),
            target,
          ),
    };
  }

  for (final target in const [Target.linuxX64, Target.linuxArm64]) {
    test('the upper word of a product is one on ${target.label}', () async {
      final found = await counted(_products, target, _multiplications);
      expect(found.values, everyElement(1), reason: '$found');
      expect(found.keys.join(' '), contains('withSigns'));
    });

    test('a carry is added at once on ${target.label}', () async {
      final found = await counted(_sums, target, _carries);
      expect(found.values, everyElement(1), reason: '$found');
      expect(found.keys.join(' '), contains('byBranch'));
      // Two sums, the comparison that sets the carry, and the return.
      final lengths = await counted(_sums, target, (code, _) => code.length);
      expect(lengths.values, everyElement(lessThan(29)), reason: '$lengths');
    });
  }
}
