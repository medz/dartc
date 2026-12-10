import 'allocation.dart';

/// Registers that a sequence of moves may change besides its destinations.
const left = 16, right = 17;

/// A move into a place, of a value from a place or of a constant's bits.
typedef Move = ({Location? from, int? bits, Location to});

/// Writes in order that perform [moves] as if at once, each to a register or
/// slot from one of them or of a constant. A cycle goes through [left], and a
/// move between slots through [right]. Constants are made last.
///
/// `dart run tool/formal.dart` checks what this writes with the checker that
/// formal/lean/dartc/aarch64/parallel_moves.lean proves.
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
