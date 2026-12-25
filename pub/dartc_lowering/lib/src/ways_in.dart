part of 'widen.dart';

/// A new block before a loop, which takes the parameters of the loop that are
/// not the same on all ways into it from outside.
typedef _Landing = ({BlockId block, List<int> differ, Set<BlockId> inside});

/// The block before the loop [id] for the ends of [entries], if one can be.
(BasicBlock<WordOp>, _Landing)? _landingFor(
  BlockId id,
  Set<BlockId> inside,
  Iterable<BasicBlock<WordOp>> entries,
  _Names names,
) {
  if (entries.isEmpty || entries.any((b) => b.end is Catch)) return null;
  final ways = [
    for (final b in entries)
      for (final edge in b.end.edges)
        if (edge.block == id) edge.arguments,
  ];
  final first = ways.first;
  final differ = [
    for (final (i, v) in first.indexed)
      if (ways.any((way) => way[i] != v)) i,
  ];
  final given = {for (final i in differ) i: names.value()};
  final block = BasicBlock<WordOp>(
    names.block(),
    given.values,
    const [],
    Jump(Edge(id, [for (final (i, v) in first.indexed) given[i] ?? v])),
  );
  return (block, (block: block.id, differ: differ, inside: inside));
}

/// [b] with its ways into loops from outside leading to what is before these.
BasicBlock<WordOp> _landing(
  BasicBlock<WordOp> b,
  Map<BlockId, _Landing> landings,
) => b.changed(
  end: b.end.mapEdges(
    (edge) => switch (landings[edge.block]) {
      final landing? when !landing.inside.contains(b.id) => Edge(
        landing.block,
        [for (final i in landing.differ) edge.arguments[i]],
      ),
      _ => edge,
    },
  ),
);

/// Eight times a number of so many bits is a number with a sign.
const _mostBits = 59;

/// What has to hold for the wide loop to begin.
extension on _Widening {
  /// Whether what is known before the loop allows it to begin.
  bool get _begins => [
    _loop.start,
    for (final sum in _loop.starts) sum.at(_loop.start),
    for (final (:from, steps: _, :limit) in _loop.limits)
      if (!from.isZero) _loop.linear(limit)!,
  ].every((first) => !first.isNumber || first.number >> _mostBits == 0);

  /// The high bits of all that the loop begins with or stops at and that is not
  /// known before. If they are zero, none of these is negative, and no sum of
  /// them wraps.
  ValueId? _belowZero(List<(ValueId, WordOp)> out) {
    final low = [
      if (!_loop.start.isNumber) _loop.entered[_loop.counter]!,
      for (final sum in _loop.starts)
        if (sum.at(_loop.start) case final first when !first.isNumber)
          _sum(first, out),
      for (final (:from, steps: _, :limit) in _loop.limits)
        if (_loop.linear(limit)! case final most
            when !from.isZero && !most.isNumber)
          _sum(most, out),
    ];
    if (low.isEmpty) return null;
    final any = low.reduce((a, b) => _add(out, OrI64(a, b)));
    return _add(out, ShiftRightI64(any, _mostBits));
  }

  /// What the counter has to be below.
  ValueId _limit(List<(ValueId, WordOp)> out) {
    final bounds = [
      for (final (:from, :steps, :limit) in _loop.limits)
        if (_sum(_loop.linear(limit)!.plus(from, -1), out) case final bound)
          steps == 1
              ? bound
              : _add(
                  out,
                  ShiftRightI64(bound, steps.bitLength - 1, signed: true),
                ),
    ];
    return bounds.reduce(
      (a, b) => _add(out, SelectI64(_add(out, SignedLessI64(b, a)), b, a)),
    );
  }
}
