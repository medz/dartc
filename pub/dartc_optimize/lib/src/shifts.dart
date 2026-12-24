part of '../dartc_optimize.dart';

/// Moves elements within an array at once where a loop moves them one by one:
/// `for (var i = 1; i < n; i++) list[i - 1] = list[i]`. No trip reads what
/// one before it wrote if a loop that counts up moves them down, or one that
/// counts down moves them up. Threads never share such a loop, and it stays for
/// few trips, which take less time than a call.
MirFunction _shiftAtOnce(MirFunction body) {
  if (body.blocks.length < 3) return body;
  final ways = <(BlockId, BlockId), Edge>{};
  final added = <BlockId, List<BasicBlock<MirOp>>>{};
  final names = _Fresh(body);
  body.dominators.loops.forEach((header, loop) {
    if (loop.length != 2) return;
    final before = body.incoming[header]!
        .where((b) => !loop.contains(b.id))
        .singleOrNull;
    if (before == null) return;
    final [a, b] = [for (final id in loop) body.blockTable[id]!];
    for (final (test, trip) in [(a, b), (b, a)]) {
      if (test.end is! Branch || trip.end is! Jump) continue;
      if (test.parameters.length != 1) continue;
      final entry = before.end.edges.singleWhere((e) => e.block == header);
      final blocks = _Shift(body, test, trip).atOnce(entry, names);
      if (blocks == null) continue;
      ways[(before.id, header)] = Edge(blocks.first.id);
      added[before.id] = blocks;
    }
  });
  if (ways.isEmpty) return body;
  return body.withBlocks([
    for (final b in body.blocks) ...[
      b.changed(end: b.end.mapEdges((e) => ways[(b.id, e.block)] ?? e)),
      ...?added[b.id],
    ],
  ]);
}

/// Names that [_body] has not used.
final class _Fresh(final MirFunction _body) {
  late var _value = _body.valueLimit;
  late var _block = _body.blockLimit;
  ValueId value() => ValueId(_value++);
  BlockId block() => BlockId(_block++);
}

/// Where the counter of a loop ends, and whether it counts up to that.
typedef _Course = ({ValueId limit, int past, bool up, Edge leave});

/// Elements move from some places beyond the counter to others.
typedef _Moved = ({int from, int to, WriteElement write});

/// A loop that may only move elements, one on each [_trip] after a [_test].
final class _Shift(
  final MirFunction _body,
  final BasicBlock<MirOp> _test,
  final BasicBlock<MirOp> _trip,
) {
  late final _counter = _test.parameters.single;

  /// The counter of a trip comes from the test or through its edge.
  late final _first = _trip.parameters.firstOrNull ?? _counter;

  late final _own = {
    _counter,
    ..._trip.parameters,
    for (final (v, _) in _test.definitions.followedBy(_trip.definitions)) v,
  };

  int? _literal(ValueId v) => switch (_body.operations[v]) {
    IntLiteral(:final value) => value,
    _ => null,
  };

  /// Whether [v] is there without the loop.
  bool _isKnown(ValueId v) => !_own.contains(v) || _literal(v) != null;

  /// How far [v] lies beyond the counter of a trip.
  int? _beyond(ValueId v) {
    if (v == _first) return 0;
    switch (_body.operations[v]) {
      case IntAdd(:final left, :final right):
        if (left == _first) return _literal(right);
        return right == _first ? _literal(left) : null;
      case IntSubtract(:final left, :final right) when left == _first:
        final less = _literal(right);
        return less == null ? null : -less;
      default:
        return null;
    }
  }

  _Course? _course() {
    final Branch(:condition, :yes, :no) = _test.end as Branch;
    final stays = yes.block == _trip.id, leave = stays ? no : yes;
    final Edge(block: back, arguments: counted) = _trip.end.edges.single;
    final test = _body.operations[condition];
    if (back != _test.id ||
        test is! IntLess ||
        !_test.definitions.every((d) => _onlyTests(d.$2))) {
      return null;
    }
    final up = (test.left == _counter) == stays;
    final limit = test.left == _counter ? test.right : test.left;
    final step = up ? 1 : -1;
    final isRead = _own.any(
      (v) =>
          _body.readers[v]?.any((b) => b != _test.id && b != _trip.id) ?? false,
    );
    if (isRead ||
        !_isKnown(limit) ||
        !leave.arguments.every((v) => v == _counter || _isKnown(v)) ||
        _beyond(counted.single) != step) {
      return null;
    }
    return (limit: limit, past: stays ? 0 : step, up: up, leave: leave);
  }

  _Moved? _moved() {
    final accesses = [
      for (final (v, op) in _trip.definitions)
        if (_beyond(v) == null && op is! IntLiteral) (v, op),
    ];
    if (accesses
        case [
          (final value, ReadElement(:final array, :final index)),
          (_, final WriteElement write),
        ]
        when write.value == value && write.array == array && _isKnown(array)) {
      final from = _beyond(index), to = _beyond(write.index);
      if (from != null && to != null) return (from: from, to: to, write: write);
    }
    return null;
  }

  /// What goes before the loop, which [entry] enters: a test of how many trips
  /// there are and all of them at once, or null if the loop does something else.
  List<BasicBlock<MirOp>>? atOnce(Edge entry, _Fresh names) {
    final course = _course(), moved = _moved();
    if (course == null || moved == null) return null;
    final (:limit, :past, :up, :leave) = course;
    final (:from, :to, :write) = moved;
    if (up ? to > from : to < from) return null;

    var definitions = <(ValueId, MirOp)>[];
    ValueId add(MirOp op) {
      final id = names.value();
      definitions.add((id, op));
      return id;
    }

    ValueId known(ValueId v) =>
        _own.contains(v) ? add(IntLiteral(_literal(v)!)) : v;
    ValueId plus(ValueId v, int n) =>
        n == 0 ? v : add(IntAdd(v, add(IntLiteral(n))));
    final first = entry.arguments.single, end = plus(known(limit), past);
    final count = add(up ? IntSubtract(end, first) : IntSubtract(first, end));
    // Only the distance of a loop with a trip is sure not to wrap.
    final some = add(up ? IntLess(first, end) : IntLess(end, first));
    final many = add(IntLess(add(IntLiteral(_fewTrips)), count));
    final both = add(IntAnd(some, many));
    final all = names.block();
    final way = BasicBlock(
      names.block(),
      const [],
      definitions,
      Branch(both, Edge(all), entry),
    );

    definitions = [];
    // A loop that counts down ends below its least element.
    final (low, least) = up ? (first, 0) : (end, 1);
    final at = plus(low, to + least), start = plus(low, from + least);
    final WriteElement(:array, :reference) = write;
    add(MoveElements(array, at, array, start, count, reference: reference));
    final left = [
      for (final v in leave.arguments) v == _counter ? end : known(v),
    ];
    return [
      way,
      BasicBlock(all, const [], definitions, Jump(Edge(leave.block, left))),
    ];
  }
}

/// On macOS ARM64 a call moves this many elements in the time of the loop.
const _fewTrips = 9;
