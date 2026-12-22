part of 'allocation.dart';

/// A value that only calls in cold blocks interrupt can stay in a register
/// that they change. Each of these calls then stores it before and loads it
/// after, and the paths without them neither move it nor save a register.
extension ColdCalls on RegisterAllocation {
  /// The word of the frame that keeps [value] across cold calls, if it needs
  /// one.
  Location? _shelfOf(ValueId value) => switch (_shelves[value]) {
    final slot? => .inSlot(slot),
    null => null,
  };

  /// Stores what [call] would lose.
  List<Move> shelve(ValueId call) => [
    if (_interrupted[call] case (:final signature, :final live)?)
      for (final value in live)
        if (_shelfOf(value) case final shelf?
            when !registers.keeps(locations[value]!.register, signature))
          (from: locations[value], bits: null, to: shelf),
  ];

  /// Loads what [call] lost, once its results are in place.
  List<Move> unshelve(ValueId call) => [
    for (final (:from, bits: _, :to) in shelve(call))
      (from: to, bits: null, to: from!),
  ];

  /// Notes that [live] are needed after [call]. The handler of a caught call
  /// finds only what the frame or a preserved register holds.
  void _interrupt(
    BasicBlock<WordOp> block,
    ValueId call,
    WordOp op,
    Set<ValueId> live,
  ) {
    final signature = op is CallDirect ? op.signature : const CallSignature();
    if (block.catches(call) || !block.cold && signature.changes == null) {
      _preserve.addAll(live);
      return;
    }
    _interrupted[call] = (signature: signature, live: [...live]);
    for (final value in live) {
      (_interruptions[value] ??= []).add(signature);
    }
  }

  /// How many of the calls that interrupt [value] change [register].
  int _losses(ValueId value, int register) =>
      (_interruptions[value] ?? const <CallSignature>[])
          .where((signature) => !registers.keeps(register, signature))
          .length;

  /// A register for a value that only cold calls interrupt. One that they
  /// leave alone and that needs no saving in this function costs nothing.
  /// Saving another takes the room of one store and one load, and spares the
  /// stack maps a slot that holds a reference.
  int? _interruptedRegister(
    ValueId value,
    List<int> pool,
    List<int> preserved,
    Set<int> busy,
  ) {
    int cost(int r) => preserved.contains(r)
        ? (saved.contains(r) ? 0 : 1)
        : switch (_losses(value, r)) {
            0 => 0,
            final n => references.contains(value) ? n + 1 : n,
          };
    int? within(int most) => _registerFor(value, [
      for (final r in pool)
        if (cost(r) <= most) r,
    ], busy);
    return within(0) ?? within(1) ?? _registerFor(value, pool, busy);
  }

  /// How often each value is read, first in the innermost loops.
  Map<ValueId, int> _countReads() {
    final reads = <ValueId, int>{};
    final loops = Dominators(function.blocks).loops.values;
    for (final block in function.blocks) {
      if (block.cold) continue;
      final depth = loops.where((loop) => loop.contains(block.id)).length;
      final trips = 1 << 4 * min(depth, 8);
      for (final value in [
        for (final (_, op) in block.definitions) ...op.inputs,
        ...block.end.inputs,
        for (final edge in block.end.edges) ...edge.arguments,
      ].expand(_read)) {
        reads[value] = (reads[value] ?? 0) + trips;
      }
    }
    return reads;
  }
}
