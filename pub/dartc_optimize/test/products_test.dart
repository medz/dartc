import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

/// Arithmetic on two words `a` and `b`, as a function of plain Dart has it.
final class _Body() {
  static const a = ValueId(0), b = ValueId(1);

  final _definitions = <(ValueId, MirOp)>[];

  ValueId _add(MirOp op) {
    final v = ValueId(2 + _definitions.length);
    _definitions.add((v, op));
    return v;
  }

  ValueId number(int n) => _add(IntLiteral(n));
  ValueId sum(ValueId x, ValueId y) => _add(IntAdd(x, y));
  ValueId product(ValueId x, ValueId y) => _add(IntMultiply(x, y));
  ValueId low(ValueId x, [int mask = 0xffffffff]) =>
      _add(IntAnd(x, number(mask)));
  ValueId high(ValueId x, {bool signed = false, int by = 32}) =>
      _add(IntShiftRight(x, number(by), signed: signed));
  ValueId up(ValueId x) => _add(IntShiftLeft(x, number(32)));
  ValueId or(ValueId x, ValueId y) => _add(IntOr(x, y));

  /// The products of the halves, by whether they have the upper ones.
  ({ValueId ll, ValueId hl, ValueId lh, ValueId hh}) products({
    bool signed = false,
    ValueId second = b,
  }) {
    final x = low(a), y = high(a, signed: signed);
    final u = low(second), v = high(second, signed: signed);
    return (
      ll: product(x, u),
      hl: product(y, u),
      lh: product(x, v),
      hh: product(y, v),
    );
  }
}

/// The operations left of [write], without the numbers in them.
List<MirOp> _left(ValueId Function(_Body f) write) {
  final body = _Body(), result = write(body);
  final f = MirFunction(const Declaration(library: 'test', name: 'product'), [
    BasicBlock(
      const BlockId(0),
      [_Body.a, _Body.b],
      body._definitions,
      Return(result),
    ),
  ]);
  return [
    for (final block in f.optimize().blocks)
      for (final (_, op) in block.definitions)
        if (op is! IntLiteral) op,
  ];
}

/// The upper word by two sums, each of which takes one of the middle products.
ValueId _inTwoSteps(
  _Body f, {
  bool signed = false,
  bool shiftsSigned = false,
  int by = 32,
  int mask = 0xffffffff,
  ValueId second = _Body.b,
}) {
  final (:ll, :hl, :lh, :hh) = f.products(signed: signed, second: second);
  final middle = f.sum(hl, f.high(ll));
  final other = f.sum(lh, f.low(middle, mask));
  return f.sum(
    f.sum(hh, f.high(middle, signed: shiftsSigned, by: by)),
    f.high(other, signed: shiftsSigned),
  );
}

/// The upper word by a sum of the three halves that meet in the middle.
ValueId _inColumns(_Body f, {bool signed = false}) {
  final (:ll, :hl, :lh, :hh) = f.products(signed: signed);
  final middle = f.sum(f.sum(f.low(lh), f.high(ll)), f.low(hl));
  return f.sum(
    f.high(middle, signed: signed),
    f.sum(f.high(hl, signed: signed), f.sum(hh, f.high(lh, signed: signed))),
  );
}

/// The upper word by a sum that takes a product and two halves, which is as
/// much as a word without a sign can hold.
ValueId _inOneSum(_Body f, {bool signed = false}) {
  final (:ll, :hl, :lh, :hh) = f.products(signed: signed);
  final middle = f.sum(hl, f.sum(f.high(ll), f.low(lh)));
  return f.sum(
    f.high(middle, signed: signed),
    f.sum(f.high(lh, signed: signed), hh),
  );
}

Matcher _isHigh({required bool signed, ValueId second = _Body.b}) => equals([
  isA<IntMultiplyHigh>().having((op) => op.signed, 'signed', signed).having(
    (op) => {op.left, op.right},
    'factors',
    {_Body.a, second},
  ),
]);

void main() {
  test('sums of the products of halves are the upper word', () {
    expect(_left(_inTwoSteps), _isHigh(signed: false));
    expect(_left(_inColumns), _isHigh(signed: false));
    expect(_left(_inOneSum), _isHigh(signed: false));
  });

  test('shifts with a sign make it the one of numbers with signs', () {
    expect(
      _left((f) => _inTwoSteps(f, signed: true, shiftsSigned: true)),
      _isHigh(signed: true),
    );
    expect(_left((f) => _inColumns(f, signed: true)), _isHigh(signed: true));
  });

  test('a square has one middle product twice', () {
    expect(
      _left((f) => _inTwoSteps(f, second: _Body.a)),
      _isHigh(signed: false, second: _Body.a),
    );
  });

  test('other sums stay', () {
    for (final write in <ValueId Function(_Body f)>[
      (f) => _inTwoSteps(f, by: 31),
      (f) => _inTwoSteps(f, mask: 0x7fffffff),
      (f) => _inTwoSteps(f, signed: true),
      (f) => _inTwoSteps(f, shiftsSigned: true),
      // One middle product and two halves can go over a word with a sign.
      (f) => _inOneSum(f, signed: true),
      // Two middle products can go over a word.
      (f) {
        final (:ll, :hl, :lh, :hh) = f.products();
        final middle = f.sum(f.sum(hl, lh), f.high(ll));
        return f.sum(hh, f.high(middle));
      },
      // The highest product takes the place of a middle one.
      (f) {
        final (:ll, hl: _, :lh, :hh) = f.products();
        final middle = f.sum(hh, f.high(ll));
        final other = f.sum(lh, f.low(middle));
        return f.sum(f.sum(hh, f.high(middle)), f.high(other));
      },
      // A middle product comes twice, and the other never.
      (f) {
        final (:ll, :hl, lh: _, :hh) = f.products();
        final middle = f.sum(hl, f.high(ll));
        final other = f.sum(hl, f.low(middle));
        return f.sum(f.sum(hh, f.high(middle)), f.high(other));
      },
    ]) {
      expect(_left(write).whereType<IntMultiplyHigh>(), isEmpty);
    }
  });

  _lowerWords();
}

void _lowerWords() {
  test('the lower halves and what moves up are the lower word', () {
    for (final write in <ValueId Function(_Body f)>[
      (f) {
        final (:ll, :hl, :lh, hh: _) = f.products();
        final other = f.sum(lh, f.low(f.sum(hl, f.high(ll))));
        return f.or(f.up(other), f.low(ll));
      },
      (f) {
        final (:ll, :hl, :lh, hh: _) = f.products(signed: true);
        return f.or(f.low(ll), f.up(f.sum(f.sum(f.low(hl), f.high(ll)), lh)));
      },
      // The factors of the middle products come in either order.
      (f) {
        final x = f.low(_Body.a), y = f.high(_Body.a);
        final ll = f.product(x, x);
        final middle = f.sum(f.product(x, y), f.product(y, x));
        return f.or(f.up(f.sum(middle, f.high(ll))), f.low(ll));
      },
    ]) {
      expect(_left(write), [isA<IntMultiply>()]);
    }
  });

  test('other lower words stay', () {
    for (final write in <ValueId Function(_Body f)>[
      (f) {
        final (:ll, :hl, :lh, hh: _) = f.products();
        return f.or(f.up(f.sum(hl, lh)), f.low(ll));
      },
      (f) {
        final (:ll, :hl, :lh, hh: _) = f.products();
        return f.or(f.up(f.sum(f.sum(hl, lh), ll)), f.low(ll));
      },
      (f) {
        final (:ll, :hl, lh: _, :hh) = f.products();
        return f.or(f.up(f.sum(f.sum(hl, hh), f.high(ll))), f.low(ll));
      },
      // Bits that meet do not add up.
      (f) {
        final (:ll, :hl, :lh, hh: _) = f.products();
        return f.or(f.up(f.sum(f.sum(hl, lh), f.high(ll))), ll);
      },
    ]) {
      expect(_left(write).whereType<IntMultiply>().length, greaterThan(1));
    }
  });
}
