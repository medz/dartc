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
/// carries: as a number and with a branch. The words are turned so that the
/// order of ints is theirs without signs.
const _sums = '''
import 'dart:ffi';
import 'package:dartc/interop.dart';

typedef _Upper = Int64 Function(Int64, Int64, Int64, Int64);

const _lowest = -0x8000000000000000;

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

/// Ciphers and what authenticates their text in the ways that public code has
/// them: a round of AES from tables, the last one, and a product of polynomials
/// bit by bit. The last function uses those of `package:tls`.
final _ciphers = () {
  int times(int a, int b) {
    var product = 0;
    for (var i = 0; i < 8; i++) {
      if (b >> i & 1 != 0) product ^= a << i;
    }
    for (var i = 14; i >= 8; i--) {
      if (product >> i & 1 != 0) product ^= 0x11b << i - 8;
    }
    return product;
  }

  int substituted(int byte) {
    var inverse = 0;
    for (var i = 1; i < 256; i++) {
      if (times(byte, i) == 1) inverse = i;
    }
    var all = 0x63;
    for (var i = 0; i < 5; i++) {
      all ^= inverse << i ^ inverse << i >> 8;
    }
    return all & 0xff;
  }

  final box = [for (var i = 0; i < 256; i++) substituted(i)];
  final table = [
    for (final s in box) times(s, 2) | s << 8 | s << 16 | times(s, 3) << 24,
  ];
  String round(String Function(int column) word) =>
      [for (var i = 0; i < 4; i++) 'to[$i] = (${word(i)}) ^ key[$i];']
          .join('\n    ');
  String byte(int column, int row) =>
      'x${column + row & 3}${row == 0 ? '' : ' >>> ${8 * row}'} & 0xff';
  return '''
import 'dart:ffi';
import 'dart:typed_data';
import 'package:dartc/interop.dart';
import 'package:tls/src/aes_gcm.dart';

const _box = <int>$box;
const _table = <int>$table;

int _turned(int x, int by) => (x << by | x >>> 32 - by) & 0xffffffff;

typedef _Round = Void Function(Pointer<Uint32>, Pointer<Uint32>, Int64);

@Export<_Round>(symbol: 'of_tables')
void ofTables(Pointer<Uint32> to, Pointer<Uint32> key, int rounds) {
  var x0 = to[0], x1 = to[1], x2 = to[2], x3 = to[3];
  for (; rounds > 0; rounds--) {
    ${round((i) => [for (var row = 0; row < 4; row++) row == 0 ? '_table[${byte(i, 0)}]' : '_turned(_table[${byte(i, row)}], ${8 * row})'].join(' ^ '))}
    x0 = to[0];
    x1 = to[1];
    x2 = to[2];
    x3 = to[3];
  }
}

@Export<Void Function(Pointer<Uint32>, Pointer<Uint32>)>(symbol: 'last_round')
void lastRound(Pointer<Uint32> to, Pointer<Uint32> key) {
  final x0 = to[0], x1 = to[1], x2 = to[2], x3 = to[3];
  ${round((i) => [for (var row = 0; row < 4; row++) '_box[${byte(i, row)}]${row == 0 ? '' : ' << ${8 * row}'}'].join(' | '))}
}

@Export<Void Function(Pointer<Int64>, Int64, Int64)>(symbol: 'bit_by_bit')
void bitByBit(Pointer<Int64> to, int high, int low) {
  final a = to[0], b = to[1];
  var x = 0, y = 0;
  for (var i = 0; i < 128; i++) {
    if ((i < 64 ? a : b) >>> 63 - (i & 63) & 1 == 1) {
      x ^= high;
      y ^= low;
    }
    final last = low & 1;
    low = low >>> 1 | high << 63;
    high >>>= 1;
    if (last == 1) high ^= 0xe1 << 56;
  }
  to[0] = x;
  to[1] = y;
}

@Export<Void Function(Int64)>(symbol: 'of_package')
void ofPackage(int length) {
  final key = Uint8List(16), text = Uint8List(length);
  AesGcm(key).apply(key, key, text, length, opens: false);
}
''';
}();

/// The rounds of AES and the products of polynomials in [code], in thousands
/// and in ones.
int _forCiphers(Uint8List code, Target target) {
  int count(int rounds, int products) => 1000 * rounds + products;
  if (target == Target.linuxX64) {
    int found(String text) => RegExp(text).allMatches(_text(code)).length;
    return count(
      found('66 (4. )?0f 38 d[cd]'), // AESENC and AESENCLAST
      found('66 (4. )?0f 3a 44'), // PCLMULQDQ
    );
  }
  int found(int mask, int word) =>
      _words(code).where((w) => w & mask == word).length;
  return count(
    found(0xfffffc00, 0x4e284800), // AESE
    found(0xbfe0fc00, 0x0ee0e000), // PMULL and PMULL2
  );
}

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
    int Function(Uint8List code, Target target) count, {
    String? of,
  }) async {
    final source = File('${work.path}/main.dart')..writeAsStringSync(text);
    final output = '${work.path}/built';
    await writeMap([
      source.path,
      '--target=${target.label}',
      '--emit=shared',
      '-o',
      output,
    ]);
    final file = File(output).readAsBytesSync();
    return {
      for (final row in File('$output.map').readAsLinesSync().skip(1))
        if (row.split('\t')
            case [final offset, final bytes, _, final library, final name, _]
            when library == (of ?? '${source.uri}') && !name.contains('main'))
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

    test('ciphers have their own on ${target.label}', () async {
      final found = await counted(_ciphers, target, _forCiphers);
      expect(found, containsPair('ofTables', 1000));
      expect(found, containsPair('lastRound', 1000));
      expect(found, containsPair('bitByBit', 12));
      final own = await counted(
        _ciphers,
        target,
        _forCiphers,
        of: 'package:tls/src/aes_gcm.dart',
      );
      // Rounds and last rounds for four blocks, and products for as many.
      final all = own.values.fold(0, (a, b) => a + b);
      expect(all, 8042, reason: '$own');
      // What is almost one of them is none.
      final changed = _ciphers
          .replaceFirst('_box = <int>[', '_box = <int>[1 ^ ')
          .replaceFirst('_table = <int>[', '_table = <int>[1 ^ ')
          .replaceFirst('0xe1 << 56', '0x61 << 56');
      final others = await counted(changed, target, _forCiphers);
      expect(others.values, everyElement(0), reason: '$others');
    });
  }
}
