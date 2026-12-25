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
  ValueId xor(ValueId x, ValueId y) => add(IntXor(x, y));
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
  const a = _Body.a, b = _Body.b;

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
