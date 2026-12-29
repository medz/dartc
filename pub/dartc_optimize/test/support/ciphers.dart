part of '../recognized_test.dart';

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
  bodyOf: (id) => id == _same ? _given : _endless,
  fieldOf: (symbol, field) => field < 0
      ? throw RangeError.value(field)
      : field < 2 || field > 257
      ? null
      : (bits: _entry(symbol, field - 2), reference: null, text: null),
);

const _same = Declaration(library: 'test', name: 'same');

/// Gives what it gets.
final _given = () {
  final w = _Writer(1);
  return w.function(w.parameters);
}();

/// Calls itself for one number less while the lowest bit of that is one.
final _endless = () {
  final w = _Writer(1), n = w.parameters.single;
  final odd = w.and(n, 1), zero = w.number(0);
  w.end(
    Branch(
      odd,
      Edge(const BlockId(1), const []),
      Edge(const BlockId(2), [zero]),
    ),
  );
  final less = w.add(IntAdd(n, w.number(-1)));
  final rest = w.add(
    StaticCall(const Declaration(library: 'test', name: 'endless'), [less]),
  );
  final [result] = w.end(Jump(Edge(const BlockId(2), [w.xor(rest, n)])), 1);
  return w.function([result]);
}();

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
/// key. The [last] one has a table of bytes. If [rejoined], the first word of
/// the key was taken out of a value and put back twice.
MirFunction _tableRound({bool last = false, bool rejoined = false}) {
  final w = _Writer(8);
  final [a, b, c, d, ...keys] = w.parameters;
  if (rejoined) {
    var lanes = w.add(JoinedHalves(keys[0], keys[1]));
    for (var i = 0; i < 2; i++) {
      final [low, high] = [
        for (final i in [0, 1]) w.add(HalfOf(lanes, i)),
      ];
      lanes = w.add(JoinedHalves(low, high));
    }
    keys[0] = w.add(HalfOf(lanes, 0));
  }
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

/// The halves of a round whose key is a value with the bytes in the other order,
/// and a number that is one more with its lower bytes in the other order.
MirFunction _turnedKey() {
  final w = _Writer(7);
  final [a, b, c, d, first, second, count] = w.parameters;
  final columns = [a, b, c, d];
  final whole = w.add(JoinedHalves(first, second));
  ValueId or(ValueId a, ValueId b) => w.add(IntOr(a, b));
  ValueId parts(ValueId x, int by, int mask) =>
      or(w.and(w.right(x, by), mask), w.left(w.and(x, mask), by));
  final keys = [
    for (final half in const [1, 0])
      () {
        var x = w.add(HalfOf(whole, half));
        x = parts(x, 8, 0x00ff00ff00ff00ff);
        x = parts(x, 16, 0x0000ffff0000ffff);
        return or(w.right(x, 32), w.left(x, 32));
      }(),
  ];
  final next = w.add(IntAdd(count, w.number(1)));
  ValueId half(int i) => [
    for (var row = 0; row < 4; row++)
      for (var j = 0; j < 2; j++)
        w.left(
          w.look(
            row,
            w.and(w.right(columns[(i + j + row) % 4], 24 - 8 * row), 0xff),
          ),
          32 * j,
        ),
  ].reduce(w.xor);
  final result = w.add(
    JoinedHalves(w.xor(half(0), keys[0]), w.xor(half(2), keys[1])),
  );
  return w.function([
    for (var i = 0; i < 2; i++) w.add(HalfOf(result, i)),
    [
      w.and(w.right(next, 24), 0xff),
      w.and(w.right(next, 8), 0xff00),
      w.left(w.and(next, 0xff00), 8),
      w.left(w.and(next, 0xff), 24),
    ].reduce(or),
  ]);
}

/// A last round whose first word has two columns, and the others one each.
MirFunction _unlikeWords() {
  final w = _Writer(4), columns = w.parameters;
  return w.function([
    for (final word in const [
      [1, 0],
      [2],
      [3],
    ])
      [
        for (final (i, column) in word.indexed)
          for (var row = 0; row < 4; row++)
            w.left(
              w.look(
                4,
                w.and(w.right(columns[(column + row) % 4], 24 - 8 * row), 0xff),
              ),
              32 * (word.length - 1 - i) + 24 - 8 * row,
            ),
      ].reduce(w.xor),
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

/// The same product by a loop that ends where a trip does. What it gives is
/// computed in the last trip.
MirFunction _lateProduct() {
  final w = _Writer(4);
  final [h0, h1, v0, v1] = w.parameters;
  final zero = w.number(0);
  final start = Edge(const BlockId(1), [zero, zero, v0, v1, zero]);
  final [z0, z1, x0, x1, i] = w.end(Jump(start), 5);
  final word = w.add(IntLess(i, w.number(64)));
  final [h] = w.end(
    Branch(word, Edge(const BlockId(2), [h0]), Edge(const BlockId(2), [h1])),
    1,
  );
  final place = w.add(IntSubtract(w.number(63), w.and(i, 63)));
  final bit = w.and(w.add(IntShiftRight(h, place, signed: false)), 1);
  final [t0, t1] = w.end(
    Branch(
      bit,
      Edge(const BlockId(3), [x0, x1]),
      Edge(const BlockId(3), [zero, zero]),
    ),
    2,
  );
  final sums = [w.xor(z0, t0), w.xor(z1, t1)];
  final low = w.add(IntOr(w.right(x1, 1), w.left(x0, 63)));
  final rest = w.add(IntMultiply(w.and(x1, 1), w.number(0xe1 << 56)));
  final high = w.xor(w.right(x0, 1), rest),
      next = w.add(IntAdd(i, w.number(1)));
  w.end(
    Branch(
      w.add(IntLess(next, w.number(128))),
      Edge(const BlockId(1), [...sums, high, low, next]),
      Edge(const BlockId(4)),
    ),
  );
  return w.function(sums);
}

/// A round of AES that reads what a loop with a product leaves, where it left
/// it.
MirFunction _roundOfProduct() {
  final product = _product(), round = _tableRound();
  final Branch(no: Edge(arguments: [high, low])) =
      product.blocks[1].end as Branch;
  final [...before, last] = product.blocks;
  final [a, b, c, d, ...keys] = round.parameters;
  var next = product.valueLimit;
  final places = {
    for (final (i, key) in keys.indexed) key: product.parameters[i],
  };
  final definitions = [...last.definitions];
  ValueId add(MirOp op) {
    definitions.add((ValueId(next), op));
    return ValueId(next++);
  }

  final half = add(IntLiteral(32)), mask = add(IntLiteral(0xffffffff));
  for (final (word, upper, lower) in [(high, a, b), (low, c, d)]) {
    places[upper] = add(IntShiftRight(word, half, signed: false));
    places[lower] = add(IntAnd(word, mask));
  }
  final [block] = round.blocks;
  for (final (v, op) in block.definitions) {
    places[v] = add(op.withInputs((v) => places[v]!));
  }
  return product.withBlocks([
    ...before,
    last.changed(
      definitions: definitions,
      end: mapTransfer(block.end, (v) => places[v]!),
    ),
  ]);
}

/// The product [first] whose words another multiplies, or if [turned] multiplies
/// by.
MirFunction _twoProducts(MirFunction first, {required bool turned}) {
  final [...before, last] = first.blocks;
  final Return(inputs: words) = last.end as Return;
  final kept = first.parameters.take(2);
  final given = Map.fromIterables(
    first.parameters,
    turned ? [...kept, ...words] : [...words, ...kept],
  );
  ValueId value(ValueId v) => given[v] ?? ValueId(first.valueLimit + v.index);
  BlockId block(BlockId id) => BlockId(before.length + id.index);
  return first.withBlocks([
    ...before,
    for (final b in first.blocks)
      BasicBlock(
        block(b.id),
        [
          if (b.id == first.blocks.first.id)
            ...last.parameters
          else
            ...b.parameters.map(value),
        ],
        [
          if (b.id == first.blocks.first.id) ...last.definitions,
          for (final (v, op) in b.definitions) (value(v), op.withInputs(value)),
        ],
        mapTransfer(
          b.end,
          value,
        ).mapEdges((e) => Edge(block(e.block), e.arguments)),
      ),
  ]);
}
