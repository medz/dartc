import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_x86_64/dartc_x86_64.dart';
import 'package:test/test.dart';

const _id = Declaration(library: 'test', name: 'wide');

String _code(int parameters, ValueId Function(WordBlock, List<ValueId>) body) {
  final f = WordBuilder(_id), b = f.block(parameters);
  b.end = Return(body(b, b.parameters));
  return compileFunction(
    f.finish(),
    _id.name,
    (d) => d.name,
  ).code.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join(' ');
}

void main() {
  test('one multiplication gives both halves of a product', () {
    for (final swapped in [false, true]) {
      final code = _code(3, (b, p) {
        final [x, y, z] = p;
        final low = b.add(MulI64(x, y));
        final sum = b.add(AddI64(low, z));
        final high = b.add(
          swapped ? MultiplyHighI64(y, x) : MultiplyHighI64(x, y),
        );
        return b.add(XorI64(sum, high));
      });
      // MUL is F7 /4, and IMUL 0F AF.
      expect(RegExp('48 f7 e.').allMatches(code), hasLength(1));
      expect(code, isNot(contains('0f af')));
    }
  });

  test('the upper half can come first', () {
    final code = _code(3, (b, p) {
      final [x, y, z] = p;
      final sum = b.add(AddI64(b.add(MultiplyHighI64(x, y)), z));
      return b.add(XorI64(sum, b.add(MulI64(x, y))));
    });
    expect(RegExp('48 f7 e.').allMatches(code), hasLength(1));
    expect(code, isNot(contains('0f af')));
  });

  test('a product of numbers with signs is IMUL', () {
    final code = _code(2, (b, p) {
      final [x, y] = p;
      final low = b.add(MulI64(x, y));
      return b.add(XorI64(low, b.add(MultiplyHighI64(x, y, signed: true))));
    });
    // IMUL of one operand is F7 /5.
    expect(RegExp('48 f7 e[89a-f]').allMatches(code), hasLength(1));
    expect(code, isNot(contains('0f af')));
  });

  test('the halves of different products take one each', () {
    final code = _code(3, (b, p) {
      final [x, y, z] = p;
      final low = b.add(MulI64(x, y));
      return b.add(XorI64(low, b.add(MultiplyHighI64(x, z))));
    });
    expect(code, contains('0f af'));
    expect(code, matches('48 f7 e.'));
  });

  _carries();
}

void _carries() {
  test('a sum that goes over a word adds its carry to the next', () {
    ValueId carried(WordBlock b, List<ValueId> p, {required bool left}) {
      final [x, y, high] = p;
      final low = b.add(AddI64(x, y));
      final bit = b.add(UnsignedLessI64(low, left ? x : y));
      final next = b.add(AddI64(high, bit));
      return b.add(XorI64(low, next));
    }

    for (final left in [false, true]) {
      final code = _code(3, (b, p) => carried(b, p, left: left));
      // ADC with zero, and neither CMP nor SETB.
      expect(code, matches('48 83 d. 00'));
      expect(code, isNot(contains('0f 92')));
      expect(code, isNot(matches('48 3[9b] ')));
    }
  });

  test('two words and a carry are one sum', () {
    for (final turned in [false, true]) {
      final code = _code(4, (b, p) {
        final [x, y, high, more] = p;
        final low = b.add(AddI64(x, y));
        final next = b.add(AddI64(high, b.add(UnsignedLessI64(low, y))));
        final sum = b.add(turned ? AddI64(next, more) : AddI64(more, next));
        return b.add(XorI64(low, sum));
      });
      // ADC of two registers.
      expect(code, matches('4[89a-f] 1[13] '));
      expect(code, isNot(contains('0f 92')));
    }
  });

  test('another comparison without signs leaves its answer in the carry', () {
    final code = _code(3, (b, p) {
      final [x, y, high] = p;
      return b.add(AddI64(b.add(UnsignedLessI64(x, y)), high));
    });
    expect(code, matches('48 3[9b] .*48 83 d. 00'));
    expect(code, isNot(contains('0f 92')));
  });
}
