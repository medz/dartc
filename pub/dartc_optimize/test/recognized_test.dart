import 'dart:math';

import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

part 'support/ciphers.dart';

/// What [function] returns, by the meaning of each operation.
List<int> _run(MirFunction function, List<int> arguments) {
  final values = <ValueId, Object>{};
  int word(ValueId v) => values[v]! as int;
  List<int> lanes(ValueId v) => values[v]! as List<int>;
  var block = function.blocks.first, given = arguments;
  while (true) {
    for (final (i, p) in block.parameters.indexed) {
      values[p] = given[i];
    }
    for (final (v, op) in block.definitions) {
      values[v] = switch (op) {
        IntLiteral(:final value) => value,
        ConstantReference(:final symbol) => symbol,
        ReadElement(:final array, :final index) =>
          word(index) >= 0 && word(index) < 256
              ? _entry(values[array]! as String, word(index))
              : throw RangeError.index(word(index), _box),
        JoinedHalves(:final left, :final right) => [word(left), word(right)],
        HalfOf(lanes: final from, :final index) => lanes(from)[index],
        ShuffledLanes(:final left, :final right, :final order) => _shuffled(
          lanes(left),
          lanes(right),
          word(order),
        ),
        LanesArithmetic(:final operation, :final left, :final right) =>
          _onLanes(operation, lanes(left), lanes(right)),
        SwapBytes(:final bytes, :final value) => [
          for (var i = 0; i < bytes; i++)
            (word(value) >>> 8 * i & 0xff) << 8 * (bytes - 1 - i),
        ].reduce((a, b) => a | b),
        BinaryWord(:final left, :final right) => _onWords(
          op,
          word(left),
          word(right),
        ),
        _ => fail('$op'),
      };
    }
    final Edge edge;
    switch (block.end) {
      case Return(:final value, :final rest):
        return [word(value), for (final v in rest) word(v)];
      case Jump(edge: final next):
        edge = next;
      case Branch(:final condition, :final yes, :final no):
        edge = word(condition) != 0 ? yes : no;
      case final end:
        fail('$end');
    }
    given = [for (final v in edge.arguments) word(v)];
    block = function.blocks.firstWhere((b) => b.id == edge.block);
  }
}

int _onWords(BinaryWord op, int a, int b) => switch (op) {
  IntAdd() => a + b,
  IntSubtract() => a - b,
  IntMultiply() => a * b,
  IntAnd() => a & b,
  IntOr() => a | b,
  IntXor() => a ^ b,
  IntShiftLeft() => a << b,
  IntShiftRight(:final signed) => signed ? a >> b : a >>> b,
  IntLess() => a < b ? 1 : 0,
  WordEquals() => a == b ? 1 : 0,
  _ => fail('$op'),
};

int _byte(List<int> lanes, int i) => lanes[i ~/ 8] >>> 8 * (i % 8) & 0xff;

List<int> _bytes(int Function(int) byte) => [
  for (final at in const [0, 8])
    [for (var i = 0; i < 8; i++) byte(at + i) << 8 * i].reduce((a, b) => a | b),
];

List<int> _shuffled(List<int> a, List<int> b, int order) => _bytes((i) {
  final from = order >> 2 * (i ~/ 4) & 3;
  return _byte(i < 8 ? a : b, 4 * from + i % 4);
});

List<int> _onLanes(LaneArithmetic operation, List<int> a, List<int> b) =>
    switch (operation) {
      .xor => [a[0] ^ b[0], a[1] ^ b[1]],
      .takeBytes => _bytes((i) => _byte(a, _byte(b, i))),
      .polynomialLow => _plainProduct(a[0], b[0]),
      .polynomialHigh => _plainProduct(a[1], b[1]),
      .aesRound || .aesLastRound => _bytes((i) {
        // Column and row of the byte, whose row was turned.
        final c = i ~/ 4, r = i % 4;
        int row(int r) => _box[_byte(a, 4 * ((c + r) % 4) + r)];
        final mixed = operation == .aesLastRound
            ? row(r)
            : _times(2, row(r)) ^
                  _times(3, row((r + 1) % 4)) ^
                  row((r + 2) % 4) ^
                  row((r + 3) % 4);
        return mixed ^ _byte(b, i);
      }),
      _ => fail('$operation'),
    };

List<int> _plainProduct(int a, int b) {
  var low = 0, high = 0;
  for (var i = 0; i < 64; i++) {
    if (b >>> i & 1 == 0) continue;
    low ^= a << i;
    if (i > 0) high ^= a >>> 64 - i;
  }
  return [low, high];
}

final _random = Random(1);
int _word() => _random.nextInt(1 << 32) << 32 | _random.nextInt(1 << 32);

/// What [function] becomes, where each value that something reads is defined.
MirFunction _recognized(MirFunction function, {bool asks = false}) {
  final next = recognizeBits(function, _program, asks: asks);
  final defined = {
    for (final b in next.blocks) ...[
      ...b.parameters,
      for (final (v, _) in b.definitions) v,
    ],
  };
  for (final b in next.blocks) {
    for (final (v, op) in b.definitions) {
      expect(defined.containsAll(op.inputs), isTrue, reason: '$v = $op');
    }
    expect(defined.containsAll(b.end.inputs), isTrue, reason: '${b.end}');
    if (b.end case Catch(:final call)) expect(defined, contains(call));
  }
  return next;
}

/// The operations on lanes that [function] has once it is recognized.
Set<LaneArithmetic> _found(MirFunction function) => {
  for (final b in _recognized(function).blocks)
    for (final (_, op) in b.definitions)
      if (op case LanesArithmetic(:final operation)) operation,
};

/// Expects that the function gives what it gave before, whatever it became.
void _expectSame(MirFunction function, {int runs = 20}) {
  final next = _recognized(function);
  if (identical(next, function)) return;
  for (var i = 0; i < runs; i++) {
    final arguments = [for (final _ in function.parameters) _word()];
    expect(_run(next, arguments), _run(function, arguments));
  }
}

/// [function] with one operation changed at random.
MirFunction _changed(MirFunction function) {
  final places = [
    for (final b in function.blocks)
      for (final (v, op) in b.definitions)
        if (op is BinaryWord || op is IntLiteral || op is ConstantReference) v,
  ];
  final place = places[_random.nextInt(places.length)];
  MirOp change(BasicBlock<MirOp> block, MirOp op) => switch (op) {
    IntLiteral(:final value) => IntLiteral(
      _random.nextBool() ? value ^ 1 << _random.nextInt(8) : value + 1,
    ),
    ConstantReference() => ConstantReference('${_random.nextInt(5)}'),
    IntXor(:final left, :final right) ||
    IntOr(:final left, :final right) => switch (_random.nextInt(4)) {
      0 => IntXor(left, right),
      1 => IntOr(left, right),
      2 => IntAnd(left, right),
      _ => IntXor(left, left),
    },
    IntAnd(:final left, :final right) => IntOr(left, right),
    IntShiftLeft(:final left, :final right) => IntShiftRight(
      left,
      right,
      signed: false,
    ),
    IntShiftRight(:final left, :final right) => IntShiftLeft(left, right),
    _ => op,
  };
  return function.withBlocks([
    for (final b in function.blocks)
      b.replacing((v, op) => v == place ? change(b, op) : op),
  ]);
}

/// Expects that a sum of many words and [first] stays as it is.
void _expectAlone(_Writer w, ValueId first) {
  var sum = first;
  for (var i = 1; i < 16; i++) {
    sum = w.xor(sum, w.left(w.parameters.single, i));
  }
  _expectKept(w.function([sum]));
}

void _expectKept(MirFunction function) =>
    expect(_recognized(function), same(function));

/// How many low halves [function] multiplies once it is recognized.
int _products(MirFunction function) => [
  for (final b in _recognized(function).blocks)
    for (final (_, op) in b.definitions)
      if (op case LanesArithmetic(operation: .polynomialLow)) op,
].length;

void _expectEndless() {
  final w = _Writer(1), n = w.parameters.single;
  final sum = w.add(
    StaticCall(const Declaration(library: 'test', name: 'endless'), [n]),
  );
  _expectAlone(w, sum);
}

/// Expects that the highest number is outside of a table and shifts all bits
/// out.
void _expectHighest() {
  const most = -1 >>> 1;
  final looked = _Writer(1);
  _expectAlone(looked, looked.look(4, looked.number(most)));
  for (final signed in [false, true]) {
    final w = _Writer(1), n = w.parameters.single;
    final bits = IntShiftRight(n, w.number(most), signed: signed);
    _expectAlone(w, w.add(bits));
  }
}

/// Expects that a function asks once, and is right with and without them.
void _expectAsks() {
  final round = _tableRound();
  final next = _recognized(round, asks: true);
  final [(asked, call as StaticCall)] = next.blocks.first.definitions;
  expect(call.target, cipherInstructions);
  final Branch(:condition, :yes, :no) = next.blocks.first.end as Branch;
  expect(condition, asked);
  MirFunction from(Edge edge) => round.withBlocks([
    BasicBlock(
      const BlockId(0),
      next.blocks.first.parameters,
      const [],
      Jump(edge),
    ),
    ...next.blocks.skip(1),
  ]);
  bool isPlain(BlockId id) =>
      !next.blockTable[id]!.definitions.any((d) => d.$2 is LanesArithmetic);
  expect([isPlain(yes.block), isPlain(no.block)], [false, true]);
  final arguments = [for (final _ in round.parameters) _word()];
  for (final edge in [yes, no]) {
    expect(_run(from(edge), arguments), _run(round, arguments));
  }
}

/// The low half of a word with its bytes in the other order: those of each pair
/// change places, by a [mask] for the lower ones, and then the pairs do.
MirFunction _turnedWord(int mask) {
  final w = _Writer(1), word = w.parameters.single;
  final pairs = w.add(
    IntOr(w.left(w.and(word, mask), 8), w.and(w.right(word, 8), 0xff00ff)),
  );
  final turned = w.add(IntOr(w.left(pairs, 16), w.right(pairs, 16)));
  return w.function([w.and(turned, 0xffffffff)]);
}

/// Expects that bytes in the other order are taken as they are asked for.
void _expectTurned() {
  final function = _turnedKey(),
      ops = [
        for (final b in _recognized(function).blocks)
          for (final (_, op) in b.definitions) op,
      ];
  expect(ops.whereType<SwapBytes>().map((op) => op.bytes), [4]);
  expect(ops.whereType<HalfOf>().length, 2);
  // Two columns make a half.
  expect(ops.whereType<IntOr>().length, 2);
  _expectSame(function);
}

void main() {
  test('a round of AES from tables', () {
    final round = _tableRound(), last = _tableRound(last: true);
    expect(_found(round), {LaneArithmetic.aesRound, LaneArithmetic.takeBytes});
    expect(_found(last), {
      LaneArithmetic.aesLastRound,
      LaneArithmetic.takeBytes,
    });
    _expectSame(round);
    _expectSame(last);
    _expectSame(_tableRound(rejoined: true));
  });

  test('a product modulo a polynomial, bit by bit', () {
    const Set<LaneArithmetic> found = {.polynomialLow, .polynomialHigh, .xor};
    for (final rest in const [0xe1 << 56, 0xe2 << 56, 0x87 << 56, 1 << 63]) {
      expect(_found(_product(rest: rest)), found);
      _expectSame(_product(rest: rest));
    }
    expect(_found(_product(trips: 127)), isEmpty);
    // Without the term one, no polynomial undoes a step.
    expect(_found(_product(rest: 0x61 << 56)), isEmpty);
  });

  test('what is nearly one of them stays right', () {
    for (final function in [
      _tableRound(),
      _tableRound(last: true),
      _product(),
    ]) {
      for (var i = 0; i < 60; i++) {
        _expectSame(_changed(function), runs: 4);
      }
    }
  });

  test('a round takes the words of a product', () {
    final function = _roundOfProduct();
    expect(_found(function), {
      LaneArithmetic.polynomialLow,
      LaneArithmetic.polynomialHigh,
      LaneArithmetic.xor,
      LaneArithmetic.aesRound,
      LaneArithmetic.takeBytes,
    });
    _expectSame(function);
  });

  test('a product feeds another', () {
    for (final first in [_product(), _lateProduct()]) {
      for (final turned in [false, true]) {
        final function = _twoProducts(first, turned: turned);
        expect(_products(function), 2 * _products(first));
        _expectSame(function);
      }
    }
  });

  test('bytes in the other order are taken at once', _expectTurned);

  test('the order of bytes turns without any other sum', _expectOrdered);

  test('a call goes away together with its handler', _expectCaught);

  test('unlike words are no round', () => _expectKept(_unlikeWords()));

  test('a call that may never return is left alone', _expectEndless);

  test('a place before a table is not looked up', () {
    final w = _Writer(1), n = w.parameters.single;
    final place = w.add(
      IntShiftRight(w.left(n, 56), w.number(56), signed: true),
    );
    _expectAlone(w, w.look(4, place));
  });

  test('the highest number is a count and a place', _expectHighest);

  test('a program can ask for the instructions', _expectAsks);
}

void _expectOrdered() {
  for (final (mask, swaps) in [(0xff00ff, 1), (0xff00fe, 0)]) {
    final function = _turnedWord(mask);
    final ops = _recognized(function).blocks.single.definitions;
    expect(ops.where((d) => d.$2 is SwapBytes), hasLength(swaps));
    _expectSame(function);
  }
}

/// Expects that nothing waits for a call that a round does not need.
void _expectCaught() {
  final round = _tableRound(), first = round.blocks.single;
  final word = round.parameters.first, call = ValueId(round.valueLimit);
  ValueId use(ValueId v) => v == word ? call : v;
  final next = _recognized(
    round.withBlocks([
      BasicBlock(first.id, first.parameters, [
        (call, StaticCall(_same, [word])),
      ], Catch(call, Edge(const BlockId(1)), Edge(const BlockId(2)))),
      BasicBlock(const BlockId(1), const [], [
        for (final (v, op) in first.definitions) (v, op.withInputs(use)),
      ], mapTransfer(first.end, use)),
      BasicBlock(const BlockId(2), const [], const [], Return(word, [word])),
    ]),
  );
  expect(_found(round), {LaneArithmetic.aesRound, LaneArithmetic.takeBytes});
  final ops = [for (final b in next.blocks) ...b.definitions.map((d) => d.$2)];
  expect(ops.whereType<StaticCall>(), isEmpty);
  expect(next.blocks.map((b) => b.end), isNot(contains(isA<Catch>())));
}
