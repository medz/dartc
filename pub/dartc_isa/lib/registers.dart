part of 'allocation.dart';

extension on RegisterAllocation {
  /// A single-use word load can disappear if the following operation
  /// reuses the other input's register. The scan still checks interference.
  void _memoryOperands(List<(ValueId, WordOp)> ops) {
    for (var i = 1; i < ops.length; i++) {
      if (ops[i - 1] case (final field, LoadWord(width: .word))
          when uses(field) == 1) {
        if (ops[i]
            case (
              final out,
              AddI64(:final left, :final right) ||
                  MulI64(:final left, :final right),
            )
            when left == field || right == field) {
          (_partners[out] ??= []).add(left == field ? right : left);
        }
      }
    }
  }

  // The linear interval includes other arms of a branch. Before spilling
  // a word carried through a call, check the actual set of occupied blocks.
  // _lastRead includes live-through blocks, even on a back edge.
  Map<ValueId, List<BlockId>> _blocksAcrossCalls() {
    final blocks = <ValueId, List<BlockId>>{
      for (final value in _preserve) value: [_origin[value]!],
    };
    for (final MapEntry(key: block, value: reads) in _lastRead.entries) {
      for (final value in reads.keys) {
        if (_origin[value] != block) blocks[value]?.add(block);
      }
    }
    return blocks;
  }

  int? _shareRegister(
    ValueId value,
    List<int> pool,
    List<int> fixed,
    List<ValueId> active,
  ) {
    final blocks = _acrossBlocks[value]!;
    final busy = {...fixed};
    for (final other in active) {
      final at = locations[other]!;
      if (!at.isRegister || !pool.contains(at.register)) continue;
      // A definition can clobber a register even without a subsequent read.
      if (blocks.any(
        (b) => _origin[other] == b || _lastRead[b]!.containsKey(other),
      )) {
        busy.add(at.register);
      }
    }
    return _registerFor(value, pool, busy);
  }

  /// Prefer an ABI argument or result, then an assigned neighbour on an
  /// edge. Either choice saves a move only if the register is available.
  int? _registerFor(ValueId value, List<int> pool, Set<int> busy) {
    bool available(int r) => pool.contains(r) && !busy.contains(r);
    // Updating a loop's value in place saves a move on every trip. An ABI
    // register would save just one after the loop.
    if (locations[_nextTrips[value]] case final at?
        when at.isRegister && available(at.register)) {
      return at.register;
    }
    if (_hints[value] case final hint? when available(hint)) return hint;
    // Prefer the bank of a single-use input's successor. If that successor
    // feeds a back edge, avoiding a move on every trip beats saving one on
    // entry. Never spill to satisfy this preference.
    final partners = _partners[value] ?? const <ValueId>[];
    final saved = uses(value) == 1 && partners.any(_preserve.contains)
        ? registers.preserved.where(available).firstOrNull
        : null;
    if (saved != null && _loopUpdates.contains(value)) return saved;
    for (final partner in partners) {
      if (locations[partner] case final at?
          when at.isRegister && available(at.register)) {
        return at.register;
      }
    }
    // A register the function already preserves costs nothing more, and
    // leaves an edge to a value that lives across a call nothing to move.
    if (partners.any(_preserve.contains)) {
      if (this.saved.where(available).firstOrNull case final kept?) {
        return kept;
      }
    }
    return saved ?? pool.where((r) => !busy.contains(r)).firstOrNull;
  }
}

/// Where a value is kept for all of its life: a register, or a slot of the
/// frame.
extension type const Location._(int _code) {
  const factory inRegister(int number) = Location._;
  factory inSlot(int index) => Location._(-1 - index);

  bool get isRegister => _code >= 0;
  int get register => _code;
  int get slot => -1 - _code;
}

/// Order slots by their final distance from FP, whichever way the
/// spill area grows. Register indices follow the preserved bank.
final class ManagedFrame(
  final List<Safepoint> _points,
  final List<int> _bank,
  Map<int, int> saved,
  final int Function(int) _distance,
) {
  final Map<int, int> _saved = {
    for (final (i, reg) in _bank.indexed) i: ?saved[reg],
  };

  void safepoint(int pc, [List<Location> live = const []]) {
    List<int>? slots, registers;
    for (final at in live) {
      if (at.isRegister) {
        final index = _bank.indexOf(at.register);
        assert(index >= 0);
        (registers ??= []).add(index);
      } else {
        (slots ??= []).add(_distance(at.slot));
      }
    }
    slots?.sort();
    registers?.sort();
    _points.add(
      Safepoint(
        pc,
        slots ?? const [],
        registers: registers ?? const [],
        saved: _saved,
      ),
    );
  }
}

/// Physical registers available to the scan and the calling convention
/// used to prefer locations for arguments and results.
final class RegisterFile({
  required final List<int> words,
  required final List<int> doubles,
  required final List<int> preserved,
  required final List<int> preservedDoubles,
  required final Iterable<(ValueId, int)> Function(List<ValueId>, CallSignature)
  arguments,
  required final int Function(CallSignature) result,

  /// Input and clobber registers of an integer division.
  final ({int quotient, int remainder})? division,
  final List<int> wordResults = const [],
  final List<int> floatingResults = const [],

  /// Addition and multiplication can read one source directly from memory.
  final bool memoryArithmetic = false,

  /// A scalar floating-point operation overwrites its left operand.
  final bool destructiveFloat = false,
}) {
  ValueId? _partner(WordOp op) => switch (op) {
    CopyI64(:final value) => value,
    BinaryF64(:final left) when destructiveFloat => left,
    _ => null,
  };

  /// Independent result banks are consumed in memory order.
  List<int> results(CallSignature signature) {
    var word = 0, fp = 0;
    return [
      for (final floating in signature.resultBanks)
        floating ? floatingResults[fp++] : wordResults[word++],
    ];
  }
}
