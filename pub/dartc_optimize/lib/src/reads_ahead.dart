part of '../dartc_optimize.dart';

/// Reads fields before a loop that no trip changes and that every trip would
/// read again behind a test of its own, such as the storage of a list behind
/// the test of the index.
MirFunction _readAhead(MirFunction body) {
  final reads = body.blocks.any(
    (b) => b.definitions.any((d) => d.$2 is ReadField),
  );
  if (!reads || !_hasLoop(body)) return body;
  final ahead = _ReadsAhead(_Entered(body));
  return ahead._loops.before.isEmpty
      ? body
      : ahead._loops.rebuild(ahead._definitions);
}

final class _ReadsAhead(final _Entered _loops) {
  late final _places = _Loops(_loops.graph, _loops.dominators);
  late final _definitions = {
    for (final b in _loops.body.blocks) b.id: b.definitions,
  };

  /// The most values that a loop keeps for this, as registers are few.
  static const _most = 4;

  this {
    // From the outer loops inwards, so that a value leaves all it can.
    _loops.headers.forEach(_leave);
  }

  void _leave(BlockId header) {
    final loop = _loops.loop(header), homes = _loops.homes;
    // A register kept across a call costs about as much as a read.
    final blocks = _loops.graph.blocks;
    if (loop.any((id) => !blocks[id]!.cold && _calls(blocks[id]!))) return;
    final moved = <_Place, (ValueId, MirOp)>{};
    final outside = _loops.entering(header)!.id;
    late final asked = _askedIn(loop);
    for (final id in _loops.dominators.inOrder(header)) {
      if (_loops.graph.blocks[id]!.cold) continue;
      for (final (v, op) in _definitions[id]!) {
        if (op is! ReadField || moved.length == _most) continue;
        final place = _readPlace(op);
        if (place == null ||
            loop.contains(homes[place.owner]) ||
            moved.containsKey(place) ||
            !_places.changes(header).keeps(place) ||
            asked.contains(place.owner) ||
            !_hasField(place.owner, op.field, header) ||
            !_isUsual(id, header, loop)) {
          continue;
        }
        moved[place] = (v, op);
        homes[v] = outside;
      }
    }
    if (moved.isEmpty) return;
    final values = {for (final (v, _) in moved.values) v};
    for (final id in loop) {
      if (_definitions[id]!.any((d) => values.contains(d.$1))) {
        _definitions[id] = [
          for (final d in _definitions[id]!)
            if (!values.contains(d.$1)) d,
        ];
      }
    }
    _loops.before[header] = moved.values.toList();
  }

  /// The values that [loop] asks for what they are. It may read a field only of
  /// some.
  Set<ValueId> _askedIn(Set<BlockId> loop) => {
    for (final id in loop)
      for (final (_, op) in _definitions[id]!)
        if (op
            case ClassTag(receiver: final value) ||
                ValueTag(:final value) ||
                IsNull(:final value))
          value,
  };

  /// Whether each way to [header] and the block itself show that [object] is
  /// one with this [field].
  bool _hasField(ValueId object, int field, BlockId header) {
    if (_loops.graph.ops[object] is NewInstance) return true;
    for (final b in _loops.body.blocks) {
      if (!_loops.dominators.dominates(b.id, header)) continue;
      for (final (_, op) in b.definitions) {
        if (op
            case ReadField(:final receiver, field: final other, weak: false) ||
                WriteField(:final receiver, field: final other)
            when receiver == object && other >= field) {
          return true;
        }
      }
      if (b.end case Branch(:final condition, :final yes, :final no)
          when yes.block != no.block &&
              b.id != header &&
              (yes.block == header ||
                  _loops.graph.incoming.count(yes.block) == 1 &&
                      _loops.dominators.dominates(yes.block, header))) {
        if (_loops.graph.ops[condition]
            case WordEquals(:final left, :final right)
            when _isClass(left, right, object)) {
          return true;
        }
      }
    }
    return false;
  }

  /// Whether [tag] is that of [object], and [number] the one of a class whose
  /// instances have fields.
  bool _isClass(ValueId tag, ValueId number, ValueId object) =>
      switch ((_loops.graph.ops[tag], _loops.graph.ops[number])) {
        (ClassTag(receiver: final value), IntLiteral()) => value == object,
        (ValueTag(:final value, :final tags), IntLiteral(value: final n)) =>
          value == object &&
              n != tags.none &&
              n != tags.boolean &&
              n != tags.integer,
        _ => false,
      };

  /// Whether only tests that differ from trip to trip lead from [header] to the
  /// block [id]. What no trip changes could tell of the object.
  bool _isUsual(BlockId id, BlockId header, Set<BlockId> loop) {
    final ops = _loops.graph.ops, homes = _loops.homes;
    for (final other in loop) {
      if (other == id || !_loops.dominators.dominates(other, id)) continue;
      switch (_loops.graph.blocks[other]!.end) {
        case Jump():
          continue;
        case Branch(:final condition)
            when ops[condition]?.inputs.any((v) => loop.contains(homes[v])) ??
                false:
          continue;
        default:
          return false;
      }
    }
    return true;
  }
}
