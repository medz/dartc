import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

const _lowest = -0x8000000000000000;

/// Arithmetic on three words, as a function of plain Dart has it.
final class _Body() {
  static const a = ValueId(0), b = ValueId(1), c = ValueId(2);

  final definitions = <(ValueId, MirOp)>[];

  ValueId add(MirOp op) {
    final v = ValueId(3 + definitions.length);
    definitions.add((v, op));
    return v;
  }

  ValueId number(int n) => add(IntLiteral(n));
  ValueId sum(ValueId x, ValueId y) => add(IntAdd(x, y));
  ValueId less(ValueId x, ValueId y) => add(IntSubtract(x, y));
  ValueId and(ValueId x, ValueId y) => add(IntAnd(x, y));
  ValueId or(ValueId x, ValueId y) => add(IntOr(x, y));
  ValueId xor(ValueId x, ValueId y) => add(IntXor(x, y));
  ValueId not(ValueId x) => xor(x, number(-1));
  ValueId top(ValueId x, {int by = 63}) =>
      add(IntShiftRight(x, number(by), signed: false));

  /// What a sum [s] of [x] and [y] carries.
  ValueId carried(ValueId x, ValueId y, ValueId s) =>
      top(or(and(x, y), and(or(x, y), not(s))));

  /// What the difference [d] of [x] and [y] borrows.
  ValueId borrowed(ValueId x, ValueId y, ValueId d) =>
      top(or(and(not(x), y), and(not(xor(x, y)), d)));
}

/// The operations left of [write], without the numbers in them. Each names its
/// words by the letters or, for what it computes, by its place.
List<String> _left(ValueId Function(_Body f) write) {
  final body = _Body(), result = write(body);
  final f = MirFunction(const Declaration(library: 'test', name: 'carry'), [
    BasicBlock(
      const BlockId(0),
      [_Body.a, _Body.b, _Body.c],
      body.definitions,
      Return(result),
    ),
  ]);
  return _texts(f.optimize());
}

List<String> _texts(MirFunction f) {
  final names = {_Body.a: 'a', _Body.b: 'b', _Body.c: 'c'};
  final texts = <String>[];
  for (final block in f.blocks) {
    for (final (v, op) in block.definitions) {
      if (op case IntLiteral(:final value)) {
        names[v] = '$value';
        continue;
      }
      names[v] = '${texts.length}';
      final inputs = op.inputs.map((x) => names[x] ?? 'p').join(' ');
      texts.add('${op.runtimeType} $inputs');
    }
  }
  return texts;
}

void main() {
  const a = _Body.a, b = _Body.b, c = _Body.c;

  test('turned words compare without signs', () {
    for (final turn in <ValueId Function(_Body f, ValueId x)>[
      (f, x) => f.xor(x, f.number(_lowest)),
      (f, x) => f.xor(f.number(_lowest), x),
      (f, x) => f.sum(x, f.number(_lowest)),
      (f, x) => f.less(x, f.number(_lowest)),
    ]) {
      expect(_left((f) => f.add(IntLess(turn(f, a), turn(f, b)))), [
        'IntCarry a b',
      ]);
      expect(_left((f) => f.add(IntLess(turn(f, a), f.number(_lowest + 5)))), [
        'IntCarry a 5',
      ]);
    }
    expect(
      _left(
        (f) => f.add(IntLess(f.xor(a, f.number(1)), f.xor(b, f.number(1)))),
      ),
      hasLength(3),
    );
    expect(
      _left((f) => f.add(IntLess(f.xor(a, f.number(_lowest)), b))),
      hasLength(2),
    );
  });

  test('the highest bits of a sum tell what it carries', () {
    expect(_left((f) => f.carried(a, b, f.sum(a, b))), [
      'IntAdd a b',
      'IntCarry 0 a',
    ]);
    expect(
      _left((f) {
        final s = f.sum(a, b);
        return f.top(f.xor(f.and(f.xor(a, b), f.not(s)), f.and(b, a)));
      }),
      ['IntAdd a b', 'IntCarry 0 a'],
    );
    expect(_left((f) => f.borrowed(a, b, f.less(a, b))), ['IntCarry a b']);
  });

  test('a sum of three words has two carries', () {
    ValueId bit(_Body f) => f.top(c);
    for (final sum in <ValueId Function(_Body f)>[
      (f) => f.sum(f.sum(a, b), bit(f)),
      (f) => f.sum(f.sum(a, bit(f)), b),
      (f) => f.sum(f.sum(bit(f), a), b),
      (f) => f.sum(a, f.sum(b, bit(f))),
    ]) {
      final left = _left((f) => f.carried(a, b, sum(f)));
      expect(left, hasLength(6), reason: '$left');
      expect(left.last, 'IntAdd 3 4', reason: '$left');
      expect(left.where((t) => t.startsWith('IntCarry')), hasLength(2));
    }
    expect(
      _left((f) => f.borrowed(a, b, f.less(f.less(a, b), bit(f)))),
      containsAll(['IntCarry a b', 'IntCarry 0 1']),
    );
  });

  test('other terms stay', () {
    for (final write in <ValueId Function(_Body f)>[
      // The third word can be more than one.
      (f) => f.carried(a, b, f.sum(f.sum(a, b), c)),
      (f) => f.carried(a, b, f.sum(f.sum(a, b), f.top(c, by: 62))),
      // The sum is of other words, or is a difference.
      (f) => f.carried(a, c, f.sum(a, b)),
      (f) => f.carried(a, b, f.less(a, b)),
      (f) => f.borrowed(b, a, f.less(a, b)),
      (f) => f.borrowed(a, b, f.sum(a, b)),
      // One operation is another.
      (f) => f.top(f.or(f.and(a, b), f.or(f.or(a, b), f.not(f.sum(a, b))))),
      (f) => f.top(f.or(f.and(a, b), f.and(f.or(a, b), f.sum(a, b)))),
    ]) {
      expect(_left(write).join(), isNot(contains('IntCarry')));
    }
  });
  _choices();
}

/// What is left of a choice between two words by [condition], and how many
/// blocks.
List<String> _chosen(
  ValueId Function(_Body f) condition,
  ValueId Function(_Body f) yes,
  ValueId Function(_Body f) no,
) {
  final body = _Body(), test = condition(body);
  final x = yes(body), y = no(body);
  const result = ValueId(100), end = BlockId(3);
  final f = MirFunction(const Declaration(library: 'test', name: 'choice'), [
    BasicBlock(
      const BlockId(0),
      [_Body.a, _Body.b, _Body.c],
      body.definitions,
      Branch(test, Edge(const BlockId(1)), Edge(const BlockId(2))),
    ),
    for (final (i, v) in [x, y].indexed)
      BasicBlock(BlockId(1 + i), const [], const [], Jump(Edge(end, [v]))),
    BasicBlock(end, const [result], const [], Return(result)),
  ]).optimize();
  return [..._texts(f), '${f.blocks.length}'];
}

void _choices() {
  const a = _Body.a, b = _Body.b, c = _Body.c;
  ValueId isLess(_Body f) => f.add(IntLess(a, b));
  ValueId carries(_Body f) => f.add(IntCarry(a, b));

  test('a choice of one or zero is the test', () {
    expect(_chosen(isLess, (f) => f.number(1), (f) => f.number(0)), [
      'IntLess a b',
      '1',
    ]);
    expect(
      _chosen(isLess, (f) => f.number(2), (f) => f.number(0)).last,
      isNot('1'),
    );
    expect(
      _chosen((f) => c, (f) => f.number(1), (f) => f.number(0)).last,
      isNot('1'),
    );
  });

  test('a word that a carry adds one to is a sum', () {
    ValueId next(_Body f) => f.sum(c, f.number(1));
    expect(_chosen(carries, next, (f) => c), [
      'IntCarry a b',
      'IntAdd c 0',
      '1',
    ]);
    expect(_chosen(carries, (f) => c, next).last, isNot('1'));
  });
}
