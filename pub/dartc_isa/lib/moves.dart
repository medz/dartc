import 'package:dartc_ir/lir.dart' show CallAddress;
import 'package:dartc_ir/ssa.dart';

import 'allocation.dart';

/// Registers that a sequence of moves may change besides its destinations.
const left = 16, right = 17;

/// A move into a place, of a value from a place or of a constant's bits.
typedef Move = ({Location? from, int? bits, Location to});

/// Writes in order that perform [moves] as if at once, each to a register or
/// slot from one of them or of a constant. A cycle goes through [left], and a
/// move between slots through [right]. Constants are made last.
List<Move> sequenceMoves(List<Move> moves) {
  final writes = <Move>[];
  void place(Location from, Location to) {
    if (!from.isRegister && !to.isRegister) {
      place(from, const .inRegister(right));
      from = const .inRegister(right);
    }
    writes.add((from: from, bits: null, to: to));
  }

  final pending = [
    for (final move in moves)
      if (move.from case final from? when from != move.to) (from, move.to),
  ];
  while (pending.isNotEmpty) {
    final ready = pending.indexWhere(
      (move) => !pending.any((other) => other.$1 == move.$2),
    );
    if (ready >= 0) {
      final (from, to) = pending.removeAt(ready);
      place(from, to);
      continue;
    }
    final (from, _) = pending.first;
    const temporary = Location.inRegister(left);
    place(from, temporary);
    for (final (i, (source, to)) in pending.indexed) {
      if (source == from) pending[i] = (temporary, to);
    }
  }
  for (final (:from, :bits, :to) in moves) {
    if (from != null || bits == null) continue;
    if (to.isRegister) {
      writes.add((from: null, bits: bits, to: to));
    } else {
      writes.add((from: null, bits: bits, to: const .inRegister(left)));
      place(const .inRegister(left), to);
    }
  }
  return writes;
}

extension ValueMoves on RegisterAllocation {
  Move moveOf(ValueId value, Location to) =>
      (from: locations[value], bits: constants[value], to: to);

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
        (from: from, bits: null, to: to),
  ];

  /// Takes the results of [call], all at once, as each can be where another
  /// one goes.
  List<Move> resultMoves(ValueId call, CallSignature signature) => [
    for (final (i, from) in registers.results(signature).indexed)
      if (locations[laneOf(call, i)] case final to?)
        (from: from, bits: null, to: to),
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
