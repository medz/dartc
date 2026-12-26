part of '../dartc_optimize.dart';

/// Puts operations that a processor has in place of what computes the same bit
/// by bit: the rounds of a cipher, and products of polynomials.
///
/// The bits of the values are known as sums of terms, whatever computes them,
/// and so are those of the new operations. Only where both are equal, the new
/// ones are taken. If the program [asks] whether the processor has them, the
/// function keeps what it was for one that has not.
MirFunction recognizeBits(
  MirFunction body,
  ProgramData data, {
  required bool asks,
}) {
  var sums = 0, unions = 0, turns = false;
  for (final block in body.blocks) {
    for (final (_, op) in block.definitions) {
      if (op is IntXor) sums++;
      if (op is IntOr) unions++;
      // Every way to turn the order of four or eight bytes has such a mask.
      if (op case IntLiteral(value: 0xff00 || 0xff00ff || 0xff00ff00ff00ff)) {
        turns = true;
      }
    }
  }
  _Recognizer recognizer() =>
      _Recognizer(body, data, isLong: sums + unions >= 12);
  final plain = turns ? recognizer().ordered() : body;
  // A product that is computed bit by bit sums two words and changes one.
  if (sums < 3) return plain;
  final next = recognizer().result();
  if (next == null) return plain;
  // What the new operations read of a loop can be the same on every trip.
  final moved = _moveOut(next);
  return asks ? _chosen(moved, plain) : moved;
}

/// A function that runs [quick] on a processor with [cipherInstructions] and
/// else [plain].
MirFunction _chosen(MirFunction quick, MirFunction plain) {
  final limit = max(quick.valueLimit, plain.valueLimit);
  final blocks = max(quick.blockLimit, plain.blockLimit);
  final asked = ValueId(2 * limit);
  final given = [
    for (var i = 1; i <= plain.parameters.length; i++) ValueId(2 * limit + i),
  ];
  Edge first(int copy) =>
      Edge(BlockId(1 + blocks * copy + plain.blocks.first.id.index), given);

  return plain.withBlocks([
    BasicBlock(const BlockId(0), given, [
      (asked, StaticCall(cipherInstructions, const [])),
    ], Branch(asked, first(0), first(1))),
    for (final (copy, body) in [quick, plain].indexed)
      for (final block in body.blocks)
        () {
          ValueId value(ValueId v) => ValueId(limit * copy + v.index);
          return BasicBlock(
            BlockId(1 + blocks * copy + block.id.index),
            block.parameters.map(value),
            [
              for (final (v, op) in block.definitions)
                (value(v), op.withInputs(value)),
            ],
            mapTransfer(block.end, value).mapEdges(
              (e) =>
                  Edge(BlockId(1 + blocks * copy + e.block.index), e.arguments),
            ),
            cold: block.cold,
          );
        }(),
  ]);
}

/// Makes the operations for something that is recognized.
final class _Maker(var int _next) {
  final definitions = <(ValueId, MirOp)>[];
  final _numbers = <int, ValueId>{};

  ValueId add(MirOp op) {
    final id = ValueId(_next++);
    definitions.add((id, op));
    return id;
  }

  ValueId number(int value) => _numbers[value] ??= add(IntLiteral(value));

  ValueId lanes(LaneArithmetic operation, ValueId a, ValueId b) =>
      add(LanesArithmetic(operation, .byte, a, b));

  /// The half of [a] at [i] and then that of [b] at [j].
  ValueId halves(ValueId a, ValueId b, int i, int j) =>
      add(ShuffledLanes(a, b, number(0x44 | 0xa * i | 0xa0 * j)));

  ValueId sum(Iterable<ValueId> values) =>
      values.reduce((a, b) => add(IntXor(a, b)));

  /// Two words of 64 bits, or the lower halves of four, as one value.
  ValueId joined(List<ValueId> words) => words.length == 2
      ? add(JoinedHalves(words[0], words[1]))
      : joined([
          for (var i = 0; i < 4; i += 2)
            add(
              IntOr(
                add(IntAnd(words[i], number(0xffffffff))),
                add(IntShiftLeft(words[i + 1], number(32))),
              ),
            ),
        ]);

  /// The two words of [value], or the four that [joined] takes.
  List<ValueId> words(ValueId value, int count) => [
    for (var i = 0; i < 2; i++)
      if (add(HalfOf(value, i)) case final half)
        if (count == 2)
          half
        else ...[
          add(IntAnd(half, number(0xffffffff))),
          add(IntShiftRight(half, number(32), signed: false)),
        ],
  ];

  /// The bytes of [value] at the places in [order].
  ValueId ordered(ValueId value, List<int> order) {
    if (order.indexed.every((p) => p.$1 == p.$2)) return value;
    int half(int at) {
      var word = 0;
      for (var i = 7; i >= 0; i--) {
        word = word << 8 | order[at + i];
      }
      return word;
    }

    return lanes(.takeBytes, value, joined([number(half(0)), number(half(8))]));
  }
}

final class _Recognizer(
  var MirFunction _body,
  final ProgramData _data, {

  /// Whether the function has as many operations as a round of a cipher for four
  /// columns, or a product without a loop.
  required final bool isLong,
}) {
  late var _next = _body.valueLimit;
  final _products = _ProductTerms();

  /// The new operations after the definition of a value.
  final _after = <ValueId, List<(ValueId, MirOp)>>{};
  final _replaced = <ValueId, ValueId>{};

  /// The calls that only compute bits.
  final _calls = <ValueId>{};

  /// Whether there is a round or a product.
  var _isFound = false;

  _Maker _maker() => _Maker(_next);

  /// The function with each word whose bytes have the order of another one
  /// turned taken from that at once.
  MirFunction ordered() {
    final bits = _BitValues(_body, _products, _data, turns: true);
    for (final block in _body.blocks) {
      for (final (v, op) in block.definitions) {
        if (op is IntOr || op is IntXor || op is IntAdd || op is IntAnd) {
          bits.of(v);
        }
      }
    }
    if (bits.turned.isEmpty) return _body;
    _turn(bits);
    _replace();
    return _body;
  }

  /// Puts what [bits] found to have bytes in the other order in the function.
  void _turn(_BitValues bits) {
    for (final MapEntry(key: v, value: op) in bits.turned.entries) {
      _after[v] = [(_replaced[v] = ValueId(_next++), op)];
    }
  }

  /// The function with the new operations, or null if there are none.
  MirFunction? result() {
    final given = _body;
    _passLoops();
    // What a loop gave comes from the new operations by now. Nothing that is
    // looked at from here on was in one that is gone.
    if (isLong) {
      _findRounds();
      _replace();
      _findProducts();
      if (identical(_body, given) && !_isFound) return null;
      _replace();
    }
    return identical(_body, given) ? null : _body.withBlocks(_simpler());
  }

  /// Puts what was found in the function.
  void _replace() {
    if (_replaced.isEmpty) return;
    ValueId use(ValueId v) => _replaced[v] ?? v;
    _body = _body.withBlocks(
      _withoutUnused([
        for (final block in _body.blocks)
          block.changed(
            definitions: [
              for (final (v, op) in block.definitions) ...[
                (v, op.withInputs(use)),
                if (_after[v] case final made?)
                  for (final (v, op) in made) (v, op.withInputs(use)),
              ],
            ],
            end: mapTransfer(block.end, use),
          ),
      ]),
    );
    _after.clear();
    _replaced.clear();
    _calls.clear();
  }

  /// Joins no words that come from the halves of the same values, but combines
  /// those.
  List<BasicBlock<MirOp>> _simpler() {
    final ops = _body.operations, whole = <ValueId, ValueId>{};
    ValueId use(ValueId v) => whole[v] ?? v;

    /// The value with the halves [a] and [b], which [maker] can make.
    ValueId? joined(_Maker maker, ValueId a, ValueId b) =>
        switch ((ops[a], ops[b])) {
          (HalfOf(index: 0, :final lanes), HalfOf(index: 1, lanes: final other))
              when lanes == other =>
            // Those of a value that goes away itself are taken from its own.
            switch (ops[lanes]) {
                  JoinedHalves(:final left, :final right) => joined(
                    maker,
                    left,
                    right,
                  ),
                  _ => null,
                } ??
                lanes,
          (
            SwapBytes(bytes: 8, value: final a),
            SwapBytes(bytes: 8, value: final b),
          ) =>
            switch (joined(maker, b, a)) {
              final lanes? => maker.ordered(lanes, [
                for (var i = 15; i >= 0; i--) i,
              ]),
              null => null,
            },
          (IntXor a, IntXor b) => switch ((
            joined(maker, a.left, b.left),
            joined(maker, a.right, b.right),
          )) {
            (final x?, final y?) => maker.lanes(.xor, x, y),
            _ => null,
          },
          _ => null,
        };

    final blocks = [
      for (final block in _body.blocks)
        block.changed(
          definitions: [
            for (final (v, op) in block.definitions)
              if (op case JoinedHalves(:final left, :final right))
                ...() {
                  final maker = _maker();
                  final lanes = joined(maker, left, right);
                  if (lanes == null) return [(v, op)];
                  whole[v] = lanes;
                  _next = maker._next;
                  return maker.definitions;
                }()
              else
                (v, op),
          ],
        ),
    ];
    return _withoutUnused([
      for (final block in blocks)
        block.changed(
          definitions: [
            for (final (v, op) in block.definitions) (v, op.withInputs(use)),
          ],
          end: mapTransfer(block.end, use),
        ),
    ]);
  }

  /// Drops what computes bits that nothing uses, and [_calls] too.
  List<BasicBlock<MirOp>> _withoutUnused(List<BasicBlock<MirOp>> blocks) {
    final pruned = pruneScalars(blocks);
    final used = {
      for (final block in pruned) ...[
        for (final (_, op) in block.definitions) ...op.inputs,
        ...block.end.inputs,
      ],
    };
    final unused = _calls.difference(used);
    if (unused.isEmpty) return pruned;
    _calls.removeAll(unused);
    return _withoutUnused([
      for (final block in pruned)
        block.changed(
          definitions: [
            for (final definition in block.definitions)
              if (!unused.contains(definition.$1)) definition,
          ],
        ),
    ]);
  }

  /// Takes what [maker] made if it gives the same bits as what it replaces.
  void _accept(_BitValues bits, _Maker maker, Map<ValueId, ValueId> replaced) {
    // What is known of a value stays, also of one that is not taken.
    _next = maker._next;
    final after = _firstOf(replaced.keys, maker.definitions);
    if (after == null || !_givesSame(bits, maker, replaced)) return;
    _isFound = true;
    _calls.addAll(bits.calls);
    (_after[after] ??= []).addAll(maker.definitions);
    _replaced.addAll(replaced);
  }

  bool _givesSame(
    _BitValues bits,
    _Maker maker,
    Map<ValueId, ValueId> replaced,
  ) {
    bits.added.addEntries([
      for (final (v, op) in maker.definitions) MapEntry(v, op),
    ]);
    for (final MapEntry(:key, :value) in replaced.entries) {
      final old = bits.of(key), made = bits.of(value);
      for (var i = 0; i < 64; i++) {
        if (old[i] == null || !_equalBits(old[i], made[i])) return false;
      }
    }
    return true;
  }

  /// The one of [values] that is defined before all others, if all that [ops]
  /// read from the function is there by then.
  ValueId? _firstOf(Iterable<ValueId> values, List<(ValueId, MirOp)> ops) {
    final given = {for (final (_, op) in ops) ...op.inputs}
      ..removeAll([for (final (v, _) in ops) v]);
    final places = <ValueId, (BlockId, int)>{};
    for (final block in _body.blocks) {
      for (final p in block.parameters) {
        if (given.contains(p)) places[p] = (block.id, -1);
      }
      for (final (i, (v, _)) in block.definitions.indexed) {
        if (given.contains(v) || values.contains(v)) places[v] = (block.id, i);
      }
    }
    final tree = _body.dominators;
    bool isBefore(ValueId v, ValueId w) {
      final (block, i) = places[v]!;
      final (other, j) = places[w]!;
      return block == other ? i <= j : tree.dominates(block, other);
    }

    return values
        .where((first) => values.every((v) => isBefore(first, v)))
        .where((first) => given.every((v) => isBefore(v, first)))
        .firstOrNull;
  }
}

/// The keys of [words] in groups, where two that share a word are in one group.
Iterable<List<ValueId>> _connected(Map<ValueId, Set<int>> words) {
  final groups = <int, List<ValueId>>{}, all = <List<ValueId>>[];
  for (final MapEntry(key: v, value: own) in words.entries) {
    var group = <ValueId>[];
    for (final word in own) {
      var other = groups[word];
      if (other == null || identical(other, group)) continue;
      if (other.length > group.length) (group, other) = (other, group);
      group.addAll(other);
      for (final w in other) {
        for (final word in words[w]!) {
          groups[word] = group;
        }
      }
      other.clear();
    }
    group.add(v);
    for (final word in own) {
      groups[word] = group;
    }
    all.add(group);
  }
  return all.toSet().where((group) => group.isNotEmpty);
}
