/// Orders moves that happen at once.
library;

import 'package:dartc_ir/lir.dart' show CallAddress;
import 'package:dartc_ir/ssa.dart';

import 'allocation.dart';

/// Registers that a sequence of moves may change besides its destinations.
const left = 16, right = 17;

/// A move into a place, of a value from a place or of a constant's bits. A
/// wide value has sixteen bytes, in a register for them or in two slots.
typedef Move = ({Location? from, int? bits, Location to, bool wide});

/// Writes in order that perform [moves] as if at once, each to a register or
/// slot from one of them or of a constant. A cycle goes through [left], and a
/// move between slots through [right], which stand for registers that hold
/// sixteen bytes in a wide move. Constants are made last.
List<Move> sequenceMoves(List<Move> moves) {
  final writes = <Move>[];
  void place(Location from, Location to, {required bool wide}) {
    if (!from.isRegister && !to.isRegister) {
      place(from, const .inRegister(right), wide: wide);
      from = const .inRegister(right);
    }
    writes.add((from: from, bits: null, to: to, wide: wide));
  }

  final pending = [
    for (final move in moves)
      if (move.from case final from? when from != move.to)
        (from, move.to, move.wide),
  ];
  while (pending.isNotEmpty) {
    final ready = pending.indexWhere(
      (move) =>
          !pending.any((other) => _share(other.$1, move.$2, other.$3, move.$3)),
    );
    if (ready >= 0) {
      final (from, to, wide) = pending.removeAt(ready);
      place(from, to, wide: wide);
      continue;
    }
    final (from, _, wide) = pending.first;
    const temporary = Location.inRegister(left);
    place(from, temporary, wide: wide);
    for (final (i, (source, to, _)) in pending.indexed) {
      if (source == from) pending[i] = (temporary, to, wide);
    }
  }
  for (final (:from, :bits, :to, :wide) in moves) {
    if (from != null || bits == null) continue;
    if (to.isRegister) {
      writes.add((from: null, bits: bits, to: to, wide: wide));
    } else {
      const word = Location.inRegister(left);
      writes.add((from: null, bits: bits, to: word, wide: wide));
      place(word, to, wide: wide);
    }
  }
  return writes;
}

/// Whether two places have a word in common.
bool _share(Location a, Location b, bool isWide, bool isOtherWide) {
  final from = a.slot, to = b.slot;
  return from == null || to == null
      ? a == b
      : from < to + (isOtherWide ? 2 : 1) && to < from + (isWide ? 2 : 1);
}

extension ValueMoves on RegisterAllocation {
  Move moveOf(ValueId value, Location to) => (
    from: locations[value],
    bits: constants[value],
    to: to,
    wide: wide.contains(value),
  );

  /// Call through the allocated address unless placing the arguments can
  /// overwrite it. Otherwise move it as part of the same parallel copy.
  ({int target, List<Move> moves}) indirectMoves(
    CallAddress site,
    int scratch,
  ) {
    final signature = site.abi ?? const CallSignature();
    final moves = [...argumentMoves(site.arguments, signature)];
    final at = locations[site.address];
    if (at != null &&
        at.isRegister &&
        registers.words.contains(at.register) &&
        !moves.any((move) => move.to == at)) {
      return (target: at.register, moves: moves);
    }
    moves.add(moveOf(site.address, .inRegister(scratch)));
    return (target: scratch, moves: moves);
  }

  List<Move> argumentMoves(List<ValueId> values, CallSignature signature) => [
    for (final (i, to) in registers.arguments(values.length, signature).indexed)
      moveOf(values[i], to),
  ];

  /// Takes the parameters from where the caller put them.
  List<Move> get entryMoves => [
    for (final (i, from) in incoming.indexed)
      if (locations[function.parameters[i]] case final to?)
        (from: from, bits: null, to: to, wide: false),
  ];

  /// Takes the results of [call], all at once, as each can be where another
  /// one goes.
  List<Move> resultMoves(ValueId call, CallSignature signature) => [
    for (final (i, from) in registers.results(signature).indexed)
      if (locations[laneOf(call, i)] case final to?)
        (from: from, bits: null, to: to, wide: false),
  ];

  List<Move> returnMoves(Return end) => [
    for (final (i, to) in registers.results(function.signature).indexed)
      moveOf(end.inputs[i], to.received),
  ];

  /// The moves an edge needs: a value already where its parameter lives
  /// needs none, which lets the branch fall through to that block.
  List<Move> edgeMoves(Edge edge) {
    final parameters = blockParameters[edge.block]!;
    return [
      for (final (i, argument) in edge.arguments.indexed)
        if (locations[parameters[i]] case final to?)
          if (moveOf(argument, to) case final move when move.from != to) move,
    ];
  }
}
