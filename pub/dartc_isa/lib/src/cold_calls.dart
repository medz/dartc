part of '../allocation.dart';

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

  /// Stores what [call] would lose, unless the entry did.
  List<Move> shelve(ValueId call) => [
    for (final (value, move) in _shelvings(call))
      if (value != entering) move,
  ];

  /// Loads what [call] lost, once its results are in place.
  List<Move> unshelve(ValueId call) => [
    for (final (_, Move(:from, :to, :wide)) in _shelvings(call))
      Move(to, from!, wide: wide),
  ];

  List<(ValueId, Move)> _shelvings(ValueId id) => [
    if (_interrupted[id] case (:final call, :final live)?)
      for (final value in live)
        if (_shelfOf(value) case final shelf?
            when !registers.leaves(call, value, locations[value]!.register))
          (value, Move(locations[value]!, shelf, wide: wide.contains(value))),
  ];

  /// The parameter in the first slot of a frame that saves no register. To
  /// store it where it arrives takes the space of the frame, so its value is
  /// there before any call.
  ValueId? _storedAtEntry() {
    if (!storesMakeFrames || saved.isNotEmpty || framedCalls.isNotEmpty) {
      return null;
    }
    for (final (i, value) in function.parameters.indexed) {
      if (_shelves[value] == 0 &&
          locations[value] == incoming[i] &&
          !wide.contains(value)) {
        return value;
      }
    }
    return null;
  }

  /// The calls that need a frame if all of them rarely run. Each builds one
  /// before it, which is gone after it, and the other paths have none. Several
  /// share one frame if more than one of them needs all of it, since that takes
  /// fewer bytes.
  Set<ValueId> _callsWithFrames() {
    if (!_links ||
        saved.isNotEmpty ||
        bufferBytes != 0 ||
        _addressesFrame ||
        [...incoming, ...locations.values].any((at) => !at.isRegister)) {
      return const {};
    }
    for (final block in function.blocks) {
      for (final (id, _) in block.definitions) {
        if (_calls.contains(id) && (!block.cold || block.catches(id))) {
          return const {};
        }
      }
    }
    return _calls.where((call) => !returnsOnly(call)).length > 1
        ? const {}
        : _calls;
  }

  /// Whether [call] with a frame of its own needs just the return address in
  /// it: it interrupts nothing, and the callee, whose convention is that of a
  /// runtime service, neither throws nor walks the stack.
  bool returnsOnly(ValueId call) =>
      registers.spares(_interrupted[call]!.call) && _shelvings(call).isEmpty;

  /// Notes that [live] are needed after the call [id]. The handler of a caught
  /// call finds only what the frame or a preserved register holds.
  void _interrupt(
    BasicBlock<WordOp> block,
    ValueId id,
    CallOp call,
    List<ValueId> live,
  ) {
    if (block.catches(id) || !block.cold && !registers.spares(call)) {
      _preserve.addAll(live);
      return;
    }
    _interrupted[id] = (call: call, live: [...live]);
    for (final value in live) {
      (_interruptions[value] ??= []).add(call);
      if (!block.cold) ((_warmCalls ??= {})[value] ??= []).add(call);
    }
  }

  /// How many registers for words all calls leave that are in [_warmCalls].
  int _wordsLeft() {
    final calls = {...?_warmCalls?.values.expand((calls) => calls)};
    return registers.words
        .where((r) => calls.every((call) => registers.keepsAny(call, r)))
        .length;
  }

  /// How many of the calls that interrupt [value] change [register].
  int _losses(ValueId value, int register) =>
      (_interruptions[value] ?? const <CallOp>[])
          .where((call) => !registers.leaves(call, value, register))
          .length;

  /// Whether the store of [value] from [register] can make the frame.
  bool _canEnter(ValueId value, int register) =>
      storesMakeFrames &&
      saved.isEmpty &&
      slots == 0 &&
      _calls.length > 1 &&
      incoming.indexed.any(
        (at) =>
            function.parameters[at.$1] == value &&
            at.$2 == Location.inRegister(register),
      );

  void _notePassing(ValueId value, int register) => _passings.update(
    (value, register),
    (times) => times + 1,
    ifAbsent: () => 1,
  );

  /// How many stores and loads it takes to save a register. The returns share
  /// their loads, but each tail call has its own.
  int _countSaving() {
    final returns = function.blocks.any(
      (b) => switch (b.end) {
        Return(:final value) => !tailCalls.contains(value),
        _ => false,
      },
    );
    return 1 + tailCalls.length + (returns ? 1 : 0);
  }

  /// A register for a value that only cold calls interrupt: one that they
  /// leave alone and that needs no saving in this function, or else one that
  /// some of them change if these take no more stores and loads than to save
  /// another. Only the calls pay for them. One that the entry stores needs
  /// just the loads, which replace the moves from where it arrives to another
  /// register and from there to where it is passed.
  int? _interruptedRegister(ValueId value, List<int> pool, int busy) {
    int? where(bool Function(int) suits) =>
        _registerFor(value, pool.where(suits).toList(), busy);
    return where(
          (r) => registers.preserves(r)
              ? saved.contains(r)
              : _losses(value, r) == 0,
        ) ??
        where(
          (r) =>
              !registers.preserves(r) &&
              (2 * _losses(value, r) <= _saving ||
                  _canEnter(value, r) &&
                      _losses(value, r) <= _passings[(value, r)]!),
        ) ??
        where(registers.preserves) ??
        _registerFor(value, pool, busy);
  }
}
