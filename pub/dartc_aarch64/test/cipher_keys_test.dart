import 'package:dartc_aarch64/src/cipher_keys.dart';
import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:test/test.dart';

void main() {
  test('rounds in a row take the key of the one before', () {
    final after = _checked([
      _block(0, 1, [
        ..._loads(5),
        (v(20), _round(v(10), v(11))),
        (v(21), _round(v(20), v(12))),
        (v(22), _round(v(21), v(13), isLast: true)),
        (v(30), StoreLanes(v(0), v(22), 160)),
      ], Return(v(0))),
    ]);
    expect(_added(after), 1);
  });

  test('a round that is read again gets its key', () {
    final after = _checked([
      _block(0, 1, [
        ..._loads(3),
        (v(20), _round(v(10), v(11))),
        (v(21), _round(v(20), v(20))),
        (v(22), _round(v(11), v(21))),
        (v(30), StoreLanes(v(0), v(22), 160)),
      ], Return(v(0))),
    ]);
    expect(_added(after), 3);
  });

  test('a loop takes the key of the trip before', () {
    final after = _checked(_loop([v(20)], out: v(3)));
    expect(_added(after), 1);
    final body = after.blocks.singleWhere((b) => b.id == const BlockId(2));
    expect(body.definitions.map((d) => d.$2), [
      isA<BinaryLanes>().having((op) => op.operation, 'operation', _keyed),
      isA<AddI64>(),
    ]);
  });

  test('a loop can hand on a state in several ways', () {
    // The round of one trip is also read after the loop, by the other state
    // of the next trip, or as the key.
    for (final back in [
      [v(20), v(20)],
      [v(20), v(3)],
      [v(4), v(20)],
      [v(21), v(20)],
      [v(3), v(20)],
      [v(10), v(21)],
    ]) {
      for (final out in [v(3), v(4), v(20), v(21)]) {
        for (final isRead in [false, true]) {
          _checked(_loop(back, out: out, isRead: isRead));
        }
      }
    }
  });
}

const v = ValueId.new;
const _plain = LaneArithmetic.aesRound;
const _keyed = LaneArithmetic.aesKeyedRound;

WordOp _round(ValueId state, ValueId key, {bool isLast = false}) =>
    BinaryLanes(isLast ? .aesLastRound : .aesRound, .byte, state, key);

List<(ValueId, WordOp)> _loads(int count) => [
  for (var i = 0; i < count; i++) (v(10 + i), LoadLanes(v(0), 16 * i)),
];

BasicBlock<WordOp> _block(
  int id,
  int parameters,
  List<(ValueId, WordOp)> definitions,
  Transfer end,
) => BasicBlock(
  BlockId(id),
  [for (var i = 0; i < parameters; i++) v(i)],
  definitions,
  end,
);

/// Four trips with the states 3 and 4, which become [back], and then stores
/// [out]. If [isRead], each trip also stores the first of them.
List<BasicBlock<WordOp>> _loop(
  List<ValueId> back, {
  required ValueId out,
  bool isRead = false,
}) {
  const states = [ValueId(3), ValueId(4)];
  final isInside = out == v(20) || out == v(21);
  final step = [
    (v(20), _round(v(3), v(11))),
    if (back.length > 1) (v(21), _round(v(4), v(3))),
    if (isRead) (v(31), StoreLanes(v(0), v(3), 160)),
    (v(22), AddI64(v(2), v(5))),
  ];
  Edge start(BlockId to) =>
      Edge(to, [v(6), for (final (i, _) in back.indexed) v(10 + i)]);
  return [
    _block(0, 1, [
      ..._loads(3),
      (v(5), ConstI64(1)),
      (v(6), ConstI64(0)),
      (v(7), ConstI64(4)),
    ], Jump(start(const BlockId(1)))),
    BasicBlock(
      const BlockId(1),
      [v(2), ...states.take(back.length)],
      [if (isInside) ...step, (v(23), EqualI64(v(2), v(7)))],
      Branch(
        v(23),
        Edge(const BlockId(3), [out]),
        Edge(const BlockId(2), [if (isInside) ...back]),
      ),
    ),
    if (isInside)
      BasicBlock(
        const BlockId(2),
        [for (var i = 0; i < back.length; i++) v(40 + i)],
        const [],
        Jump(
          Edge(const BlockId(1), [
            v(22),
            for (var i = 0; i < back.length; i++) v(40 + i),
          ]),
        ),
      )
    else
      BasicBlock(
        const BlockId(2),
        const [],
        step,
        Jump(Edge(const BlockId(1), [v(22), ...back])),
      ),
    BasicBlock(
      const BlockId(3),
      [v(8)],
      [(v(30), StoreLanes(v(0), v(8), 176))],
      Return(v(0)),
    ),
  ];
}

/// The changed function of [blocks], which has to store the same.
LirFunction _checked(List<BasicBlock<WordOp>> blocks) {
  final before = LirFunction(
    const Declaration(library: 'test', name: 'rounds'),
    blocks,
  );
  final after = addKeysFirst(before);
  for (final block in after.blocks) {
    for (final (_, op) in block.definitions) {
      if (op is! BinaryLanes) continue;
      expect(op.operation, isNot(anyOf(_plain, LaneArithmetic.aesLastRound)));
    }
  }
  expect(_stored(after), _stored(before));
  return after;
}

int _added(LirFunction function) => [
  for (final block in function.blocks)
    for (final (_, op) in block.definitions)
      if (op case BinaryLanes(operation: .xor)) op,
].length;

/// What [function] stores, in order. Lanes are a set of terms that are added,
/// where a term is a loaded value or the substitution of such a set.
List<String> _stored(LirFunction function) {
  final words = <ValueId, int>{}, lanes = <ValueId, Set<String>>{};
  final stored = <String>[];
  Set<String> added(Set<String> a, Set<String> b) =>
      a.union(b).difference(a.intersection(b));
  Set<String> substituted(Set<String> a, bool isLast) => {
    '${isLast ? 'last' : 'round'}(${([...a]..sort()).join('+')})',
  };

  void run(ValueId id, WordOp op) {
    switch (op) {
      case ConstI64(:final bits):
        words[id] = bits;
      case AddI64(:final left, :final right):
        words[id] = words[left]! + words[right]!;
      case EqualI64(:final left, :final right):
        words[id] = words[left] == words[right] ? 1 : 0;
      case LoadLanes(:final offset):
        lanes[id] = {'at $offset'};
      case RepeatLane(:final value):
        expect(words[value], 0);
        lanes[id] = {};
      case StoreLanes(:final value, :final offset):
        stored.add('$offset: ${[...lanes[value]!]..sort()}');
      case BinaryLanes(:final operation, :final left, :final right):
        final a = lanes[left]!, b = lanes[right]!;
        lanes[id] = switch (operation) {
          .xor => added(a, b),
          .aesRound => added(substituted(a, false), b),
          .aesLastRound => added(substituted(a, true), b),
          .aesKeyedRound => substituted(added(a, b), false),
          .aesKeyedLastRound => substituted(added(a, b), true),
          _ => fail('$operation'),
        };
      default:
        fail('$op');
    }
  }

  var block = function.blocks.first;
  while (true) {
    for (final (id, op) in block.definitions) {
      run(id, op);
    }
    final Edge edge;
    switch (block.end) {
      case Jump(edge: final next):
        edge = next;
      case Branch(:final condition, :final yes, :final no):
        edge = words[condition] == 1 ? yes : no;
      case _:
        return stored;
    }
    block = function.blockTable[edge.block]!;
    final values = [for (final a in edge.arguments) words[a] ?? lanes[a]!];
    for (final (i, p) in block.parameters.indexed) {
      words.remove(p);
      lanes.remove(p);
      if (values[i] case final int n) words[p] = n;
      if (values[i] case final Set<String> n) lanes[p] = n;
    }
  }
}
