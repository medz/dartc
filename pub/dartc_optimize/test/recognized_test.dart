import 'dart:math';

import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

/// The substitution of AES by its definition: the inverse in GF(2^8), found by
/// trying, and then five bits of it for each one.
final _box = [
  for (var i = 0; i < 256; i++)
    () {
      var inverse = 0;
      for (var j = 1; j < 256; j++) {
        if (_times(i, j) == 1) inverse = j;
      }
      var result = 0x63;
      for (var bit = 0; bit < 8; bit++) {
        for (final by in const [0, 4, 5, 6, 7]) {
          result ^= (inverse >> (bit + by) % 8 & 1) << bit;
        }
      }
      return result;
    }(),
];

int _times(int a, int b) {
  var product = 0;
  for (var i = 7; i >= 0; i--) {
    product <<= 1;
    if (product & 0x100 != 0) product ^= 0x11b;
    if (b >> i & 1 != 0) product ^= a;
  }
  return product;
}

/// The columns that the byte of each row adds to, with row 0 highest.
int _column(int row, int byte) {
  final s = _box[byte];
  final rows = [_times(2, s), s, s, _times(3, s)];
  return [for (var i = 0; i < 4; i++) rows[(i - row) % 4] << 24 - 8 * i]
      .reduce((a, b) => a | b);
}

/// Table `row` for the four rows, and the plain substitution as table 4.
int _entry(String table, int at) => switch (int.parse(table)) {
  4 => _box[at],
  final row => _column(row, at),
};

final ProgramData _program = (
  bodyOf: (_) => null,
  fieldOf: (symbol, field) => field < 2 || field > 257
      ? null
      : (bits: _entry(symbol, field - 2), reference: null, text: null),
);

/// Writes the blocks of a function, whose last operations are what it returns.
final class _Writer(int count) {
  final blocks = <BasicBlock<MirOp>>[];
  late List<ValueId> parameters;
  final _definitions = <(ValueId, MirOp)>[];
  var _next = 0;

  this {
    parameters = [for (var i = 0; i < count; i++) make()];
  }

  ValueId make() => ValueId(_next++);
  ValueId add(MirOp op) {
    final v = make();
    _definitions.add((v, op));
    return v;
  }

  ValueId number(int n) => add(IntLiteral(n));
  ValueId xor(ValueId a, ValueId b) => add(IntXor(a, b));
  ValueId and(ValueId a, int mask) => add(IntAnd(a, number(mask)));
  ValueId left(ValueId a, int n) => add(IntShiftLeft(a, number(n)));
  ValueId right(ValueId a, int n) =>
      add(IntShiftRight(a, number(n), signed: false));
  ValueId look(int table, ValueId at) =>
      add(ReadElement(add(ConstantReference('$table')), at, reference: false));

  /// Ends a block, and starts the next one with as many parameters.
  List<ValueId> end(Transfer end, [int next = 0]) {
    blocks.add(
      BasicBlock(BlockId(blocks.length), parameters, [..._definitions], end),
    );
    _definitions.clear();
    return parameters = [for (var i = 0; i < next; i++) make()];
  }

  MirFunction function(List<ValueId> results) {
    end(Return(results.first, results.skip(1).toList()));
    return MirFunction(
      const Declaration(library: 'test', name: 'function'),
      blocks,
      signature: CallSignature(
        resultLanes: List.filled(results.length, Lane.word),
      ),
    );
  }
}

/// A round with tables for four columns, whose first row is highest, and the
/// key. The [last] one has a table of bytes.
MirFunction _tableRound({bool last = false}) {
  final w = _Writer(8);
  final [a, b, c, d, ...keys] = w.parameters;
  final columns = [a, b, c, d];
  return w.function([
    for (var i = 0; i < 4; i++)
      w.xor(
        [
          for (var row = 0; row < 4; row++)
            () {
              final from = columns[(i + row) % 4];
              final byte = w.and(w.right(from, 24 - 8 * row), 0xff);
              return last
                  ? w.left(w.look(4, byte), 24 - 8 * row)
                  : w.look(row, byte);
            }(),
        ].reduce(last ? (a, b) => w.add(IntOr(a, b)) : w.xor),
        keys[i],
      ),
  ]);
}

/// The product of the 128 bits in the first two words and those in the others,
/// highest first, as GCM defines it: the first bit is the lowest coefficient.
/// The [rest] is what x^128 leaves, x^7 + x^2 + x + 1 for GCM.
MirFunction _product({int rest = 0xe1 << 56, int trips = 128}) {
  final w = _Writer(4);
  final [h0, h1, v0, v1] = w.parameters;
  final zero = w.number(0);
  final [z0, z1, x0, x1, i] = w.end(
    Jump(Edge(const BlockId(1), [zero, zero, v0, v1, zero])),
    5,
  );
  w.end(
    Branch(
      w.add(IntLess(i, w.number(trips))),
      Edge(const BlockId(2)),
      Edge(const BlockId(7), [z0, z1]),
    ),
  );
  final word = w.add(IntLess(i, w.number(64)));
  final [h] = w.end(
    Branch(word, Edge(const BlockId(3), [h0]), Edge(const BlockId(3), [h1])),
    1,
  );
  final place = w.and(w.add(IntSubtract(w.number(63), i)), 63);
  final bit = w.add(IntAnd(h, w.add(IntShiftLeft(w.number(1), place))));
  w.end(
    Branch(
      w.add(WordEquals(bit, w.number(0))),
      Edge(const BlockId(5), [z0, z1]),
      Edge(const BlockId(4)),
    ),
  );
  final sums = [w.xor(z0, x0), w.xor(z1, x1)];
  final [y0, y1] = w.end(Jump(Edge(const BlockId(5), sums)), 2);
  final low = w.add(IntOr(w.right(x1, 1), w.left(x0, 63)));
  final carry = w.and(x1, 1);
  final high = w.right(x0, 1);
  final next = w.number(1);
  final turned = w.xor(high, w.add(IntMultiply(carry, w.number(rest))));
  w.end(
    Jump(Edge(const BlockId(1), [y0, y1, turned, low, w.add(IntAdd(i, next))])),
  );
  w.end(Unreachable());
  w.parameters = [w.make(), w.make()];
  return w.function(w.parameters);
}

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

/// The operations on lanes that [function] has once it is recognized.
Set<LaneArithmetic> _found(MirFunction function) => {
  for (final b in recognizeBits(function, _program, asks: false).blocks)
    for (final (_, op) in b.definitions)
      if (op case LanesArithmetic(:final operation)) operation,
};

/// Expects that the function gives what it gave before, whatever it became.
void _expectSame(MirFunction function, {int runs = 20}) {
  final next = recognizeBits(function, _program, asks: false);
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
  });

  test('a product modulo a polynomial, bit by bit', () {
    final found = {
      LaneArithmetic.polynomialLow,
      LaneArithmetic.polynomialHigh,
      LaneArithmetic.xor,
    };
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

  test('a program can ask for the instructions', () {
    final round = _tableRound();
    final next = recognizeBits(round, _program, asks: true);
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
  });
}
