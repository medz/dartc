part of '../dartc_optimize.dart';

/// Lets a loop such as `for (; i < n; i += 1)` run only while the indices that
/// each trip checks first are in range, instead of testing them on each trip.
/// If it ends too early for that, the next trip is one that fails, so a cold
/// copy of its first blocks makes it.
MirFunction _limitLoops(MirFunction body) {
  if (body.blocks.length < 5) return body;
  final limits = _Limits(body);
  limits._loops.headers.forEach(limits.set);
  if (limits._changed.isEmpty) return body;
  final blocks = [
    for (final b in body.blocks) ...[
      ...?limits._before[b.id],
      limits._changed[b.id] ?? b,
      ...?limits._behind[b.id],
    ],
  ];
  return _numberValues(_joinPaths(body.withBlocks(_reachable(blocks))));
}

/// The test of a loop. It goes on while the value is below the limit, or at
/// most that if the limit is included.
typedef _Limit = ({
  ValueId value,
  ValueId limit,
  bool isIncluded,
  Edge stay,
  Edge leave,
});

/// What a loop must stay below: a length less what comes to the value that the
/// loop limits before the index is tested, a value that stays or a number.
final class _Most(final ValueId length, final ValueId? more, var int distance);

final class _Limits(final MirFunction _body) {
  late final _loops = _Entered(_body);
  late final _graph = _loops.graph;
  late final _checks = _Checks(_body);
  late final _ranges = _checks._ranges;
  late var _nextBlock = _body.blockLimit;
  final _changed = <BlockId, BasicBlock<MirOp>>{};
  final _before = <BlockId, List<BasicBlock<MirOp>>>{};
  final _behind = <BlockId, List<BasicBlock<MirOp>>>{};

  void set(BlockId id) {
    final header = _graph.blocks[id]!;
    final limit = header.cold ? null : _limitOf(header);
    if (limit == null || _loops.entering(id)!.end is! Jump) return;
    final first = <BasicBlock<MirOp>>[];
    final bounds = <_Most>[], gone = <BlockId>{};
    var count = 0;
    for (
      var b = _graph.blocks[limit.stay.block]!;
      _checks._follows(b);
      b = _graph.blocks[b.end.edges.first.block]!
    ) {
      first.add(b);
      if (b.end is Jump) continue;
      final check = _checks._checkOf(b);
      if (check == null) break;
      if (_needOf(id, limit, check) case (final more, final distance)) {
        final length = check.length;
        final known = bounds
            .where((b) => b.length == length && b.more == more)
            .firstOrNull;
        if (known == null) {
          bounds.add(_Most(length, more, distance));
        } else {
          known.distance = max(known.distance, distance);
        }
        gone.add(b.id);
        count = first.length;
      }
    }
    if (count == 0) return;
    final left = _block();
    _enter(header, limit, bounds, left);
    _behind[id] = _leave(limit, first.take(count).toList(), left);
    for (final b in first) {
      if (gone.contains(b.id)) {
        _changed[b.id] = b.changed(end: Jump(b.end.edges.first));
      }
    }
  }

  bool _isFixed(BlockId header, ValueId v) =>
      !_loops.loop(header).contains(_loops.homes[v]) ||
      _ranges._literal(v) != null;

  _Limit? _limitOf(BasicBlock<MirOp> header) {
    if (header.end case Branch(:final condition, :final yes, :final no)) {
      if (_graph.ops[condition] case IntLess(:final left, :final right)) {
        final inside = _loops.loop(header.id);
        final isIncluded = !inside.contains(yes.block);
        final (stay, leave) = isIncluded ? (no, yes) : (yes, no);
        final (value, limit) = isIncluded ? (right, left) : (left, right);
        if (inside.contains(stay.block) &&
            !inside.contains(leave.block) &&
            !_isFixed(header.id, value) &&
            _isFixed(header.id, limit)) {
          return (
            value: value,
            limit: limit,
            isIncluded: isIncluded,
            stay: stay,
            leave: leave,
          );
        }
      }
    }
    return null;
  }

  /// How far the index of [check] is from the value that the loop limits, as a
  /// value that no trip changes and a number. The index must not be negative on
  /// any trip, whatever the check says.
  (ValueId?, int)? _needOf(BlockId header, _Limit limit, _Check check) {
    if (!_isFixed(header, check.length)) return null;
    final at = _Point(header, limit.isIncluded ? .no : .yes);
    final (base, offset) = _ranges._moved(limit.value) ?? (limit.value, 0);
    final distance = check.offset - offset;
    if (check.base == base) {
      return distance.abs() <= _low &&
              _ranges._atLeast(limit.value, null, -distance, at)
          ? (null, distance)
          : null;
    }
    if (_graph.ops[check.index] case IntAdd(:final left, :final right)) {
      final more = left == limit.value ? right : left;
      if ((left == limit.value || right == limit.value) &&
          _isFixed(header, more) &&
          _ranges._natural(more, at) &&
          _ranges._natural(limit.value, at)) {
        return (more, 0);
      }
    }
    return null;
  }

  /// The value [v] that no trip changes, for a block before the loop. A number
  /// can have its definition in the loop, so it gets another one.
  ValueId _ahead(List<(ValueId, MirOp)> definitions, ValueId v) =>
      switch (_ranges._literal(v)) {
        final n? => _define(definitions, IntLiteral(n)),
        null => v,
      };

  ValueId _define(List<(ValueId, MirOp)> definitions, MirOp op) =>
      _checks._define(definitions, op);

  BlockId _block() => BlockId(_nextBlock++);

  /// Takes the lowest limit before the loop, which leads to [left] now.
  void _enter(
    BasicBlock<MirOp> header,
    _Limit limit,
    List<_Most> bounds,
    BlockId left,
  ) {
    final way = _loops.entering(header.id)!;
    final added = <BasicBlock<MirOp>>[];
    var id = _block(), parameters = const <ValueId>[];
    ValueId? known;
    final entry = Edge(id);
    for (final _Most(:length, :more, :distance) in bounds) {
      final own = <(ValueId, MirOp)>[];
      final lowest = known ?? _ahead(own, limit.limit);
      final less = more == null
          ? _define(own, IntLiteral(distance))
          : _ahead(own, more);
      var most = _define(own, IntSubtract(_ahead(own, length), less));
      if (limit.isIncluded) {
        final one = _define(own, IntLiteral(1));
        most = _define(own, IntSubtract(most, one));
      }
      final isLower = _define(own, IntLess(most, lowest));
      final next = _block();
      added.add(
        BasicBlock(
          id,
          parameters,
          own,
          Branch(isLower, Edge(next, [most]), Edge(next, [lowest])),
        ),
      );
      id = next;
      parameters = [known = ValueId(_checks._next++)];
    }
    added.add(BasicBlock(id, parameters, const [], way.end));
    _changed[way.id] = way.changed(end: Jump(entry));
    _before[header.id] = added;
    final own = [...header.definitions];
    _changed[header.id] = header.changed(
      definitions: own,
      end: _test(own, limit, known!, limit.stay, Edge(left)),
    );
  }

  /// Goes to [stay] while the value of [limit] is not beyond [most].
  Branch _test(
    List<(ValueId, MirOp)> own,
    _Limit limit,
    ValueId most,
    Edge stay,
    Edge leave,
  ) => limit.isIncluded
      ? Branch(_define(own, IntLess(most, limit.value)), leave, stay)
      : Branch(_define(own, IntLess(limit.value, most)), stay, leave);

  /// Asks after the loop whether it had to end, and otherwise makes the trip
  /// that fails, which goes through [first] and fails at the end of the last
  /// one if it did not before.
  List<BasicBlock<MirOp>> _leave(
    _Limit limit,
    List<BasicBlock<MirOp>> first,
    BlockId left,
  ) {
    final names = <ValueId, ValueId>{};
    ValueId use(ValueId v) => names[v] ?? v;
    BasicBlock<MirOp> copy(BlockId id, BasicBlock<MirOp> b) {
      final own = <(ValueId, MirOp)>[];
      for (final (v, op) in b.definitions) {
        final now = op.withInputs(use);
        names[v] = _define(own, now);
      }
      return BasicBlock(id, const [], own, mapTransfer(b.end, use), cold: true);
    }

    var id = _block();
    final trip = Edge(id), added = <BasicBlock<MirOp>>[];
    for (final (i, b) in first.indexed) {
      final made = copy(id, b);
      if (b.end case Branch(:final no)) {
        final fails = _block();
        added.addAll([
          made.changed(
            end: i + 1 == first.length
                ? Jump(Edge(fails))
                : Branch(
                    use((b.end as Branch).condition),
                    Edge(id = _block()),
                    Edge(fails),
                  ),
          ),
          copy(fails, _graph.blocks[no.block]!),
        ]);
      } else {
        added.add(made.changed(end: Jump(Edge(id = _block()))));
      }
    }
    final own = <(ValueId, MirOp)>[];
    final end = _test(own, limit, limit.limit, trip, limit.leave);
    return [BasicBlock(left, const [], own, end), ...added];
  }
}
