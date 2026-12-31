part of '../allocation.dart';

extension on RegisterAllocation {
  /// Finds the words that blocks load last and only to compare them with
  /// another word. The comparison takes no address that the operation before
  /// adds up.
  void _compareInMemory() {
    for (final block in function.blocks) {
      if (block.end case Branch(:final condition)
          when comparisons[condition] is CompareI64) {
        final ops = block.definitions, at = ops.length - 2;
        if (at < 0 || ops.last.$1 != condition) continue;
        if (ops[at] case (final id, LoadWord(:final address, width: .word))
            when uses(id) == 1 &&
                ops.last.$2.inputs.contains(id) &&
                !ops.last.$2.inputs.any(constants.containsKey) &&
                (at == 0 || ops[at - 1].$1 != address)) {
          _comparedInMemory.add(id);
        }
      }
    }
  }

  /// Whether [a] and [b] are needed at one point. The definition of one is
  /// then on every path to that of the other, which finds the first live.
  bool _meet(ValueId a, ValueId b) => _finds(a, b) || _finds(b, a);

  /// Whether [other] is needed in the block of [value] while [value] is.
  bool _finds(ValueId value, ValueId other) {
    final block = _origin[value.index];
    final end = _lastReads.of(other, block);
    if (_origin[other.index] != block) {
      return end >= 0 && _first[value.index] <= end;
    }
    final start = max(_start[block], _first[value.index]);
    final from = max(_start[block], _first[other.index]);
    return start <= max(end, from) &&
        from <= max(_lastReads.of(value, block), start);
  }

  /// The registers that [value] can have. The conventions of C preserve no more
  /// than the lower half of lanes everywhere, so a call leaves them in slots.
  List<int> _poolOf(ValueId value) => switch (_warmCalls?[value]) {
    null => _bankOf(value),
    final calls => [
      for (final r in _bankOf(value))
        if (calls.every((call) => registers.leaves(call, value, r))) r,
    ],
  };

  List<int> _bankOf(ValueId value) => switch ((
    crosses: _preserve.contains(value),
    floating: doubles.contains(value),
  )) {
    (crosses: true, floating: true) =>
      wide.contains(value) ? const [] : registers.preservedDoubles,
    (crosses: true, floating: false) => registers.preserved,
    (crosses: false, floating: true) => registers.doubles,
    (crosses: false, floating: false) => registers.words,
  };

  void _divide(List<(ValueId, WordOp)> defs, int i, int position) {
    final bank = registers.division;
    if (bank == null) return;
    final (id, op) = defs[i];
    if (op is MulI64 || op is MultiplyHighI64) {
      final high = op is MulI64 ? highHalf(defs, i) : id;
      if (high == null || op is! MulI64 && highHalf(defs, i - 1) != null) {
        return;
      }
      _divides.add(position);
      if (op is MulI64) _hints[id] = bank.quotient;
      _hints[high] = bank.remainder;
      return;
    }
    final divisor = constants[(op as DivideI64).right];
    if (op is UnsignedDivideI64 &&
        divisor != null &&
        divisor > 0 &&
        divisor & (divisor - 1) == 0) {
      return;
    }
    _divides.add(position);
    _hints[id] = bank.quotient;
    if (remainder(defs, i) case final result?) {
      _hints[result] = bank.remainder;
    }
  }

  /// The registers of a division that [value] outlives.
  List<int> _divided(ValueId value) {
    final start = _first[value.index];
    var low = 0, high = _divides.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      _divides[middle] < start ? low = middle + 1 : high = middle;
    }
    return low < _divides.length && _divides[low] <= _last[value.index]
        ? [registers.division!.quotient, registers.division!.remainder]
        : const [];
  }

  /// The registers that [value] cannot have while [others] are kept, a bit for
  /// each.
  int _busy(ValueId value, List<ValueId> others) {
    var busy = 0;
    for (final register in _divided(value)) {
      busy |= 1 << register;
    }
    for (final other in others) {
      final at = locations[other]!;
      if (at.isRegister) busy |= 1 << at.register;
    }
    return busy;
  }

  /// Takes a register in [pool] from the value among [holders] that a slot
  /// costs least, if that is less than for [value], and moves it to one.
  /// Of several, the one that ends last gives way.
  int? _evict(ValueId value, Iterable<int> pool, Iterable<ValueId> holders) {
    final held = <int, List<ValueId>>{};
    for (final other in holders) {
      if (locations[other]! case final at
          when at.isRegister && pool.contains(at.register)) {
        (held[at.register] ??= []).add(other);
      }
    }
    int accesses(ValueId v) => _accesses[v.index];
    int? taken;
    ValueId? last;
    for (final MapEntry(key: register, value: values) in held.entries) {
      if (values case [final other]
          when accesses(other) < accesses(last ?? value) ||
              last != null &&
                  accesses(other) == accesses(last) &&
                  _last[other.index] > _last[last.index]) {
        (taken, last) = (register, other);
      }
    }
    if (last == null) return null;
    _move(last, taken!);
    return taken;
  }

  /// Moves [value] out of [register]. One that no call takes it from can use
  /// any other that is free.
  void _move(ValueId value, int register) {
    final others = [
      for (final other in locations.keys)
        if (other != value && _first[other.index] >= 0 && _meet(other, value))
          other,
    ];
    final slot = _shelves.remove(value);
    final busy = _busy(value, others) | 1 << register;
    final free = _registerFor(value, _poolOf(value), busy);
    if (free != null) {
      _take(value, free);
    } else {
      locations[value] = slot == null ? _memoryFor(value) : .inSlot(slot);
    }
  }

  /// Prefer an ABI argument or result, then an assigned neighbour on an
  /// edge. Either choice saves a move only if the register is available.
  int? _registerFor(ValueId value, List<int> pool, int busy) {
    bool isFree(int r) => busy >> r & 1 == 0;
    bool available(int r) => isFree(r) && pool.contains(r);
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
    if (saved != null) return saved;
    final free = pool.where(isFree);
    if (locations[_avoided[value]] case final at? when at.isRegister) {
      final other = free.where((r) => r != at.register).firstOrNull;
      if (other != null &&
          (!registers.preserves(other) || this.saved.contains(other))) {
        return other;
      }
    }
    return free.firstOrNull;
  }
}

/// Where a value is kept for all of its life: a register, a slot of the
/// frame, or a word of the area through which a call passes what registers
/// do not hold. The callee can overwrite the words that came in.
extension type const Location._(int _code) implements Object {
  const factory inRegister(int number) = Location._;
  factory inSlot(int index) => Location._(-1 - index);
  factory incoming(int index) => Location._(_area + 2 * index);
  factory outgoing(int index) => Location._(_area + 2 * index + 1);

  static const _area = 1 << 16;

  bool get isRegister => _code >= 0 && _code < _area;
  int get register => _code;
  int? get slot => _code < 0 ? -1 - _code : null;
  int? get incomingWord => _code >= _area && _code.isEven ? _word : null;
  int? get outgoingWord => _code >= _area && _code.isOdd ? _word : null;
  int get _word => (_code - _area) ~/ 2;

  /// The same place as the function that is called sees it.
  Location get received => outgoingWord == null ? this : .incoming(_word);
}

/// A move into a place, of a value from a place or of a constant's bits. A
/// wide value has sixteen bytes, in a register for them or in two slots.
final class const Move(
  final Location? from,
  final Location to, {
  final int? bits,
  final bool wide = false,
}) {
  @override
  bool operator ==(Object other) =>
      other is Move &&
      from == other.from &&
      bits == other.bits &&
      to == other.to &&
      wide == other.wide;

  @override
  int get hashCode => Object.hash(from, bits, to);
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

  /// Records where the frame has roots at the return address [pc]: in the
  /// places of [live] values and [storage] below the frame record.
  void safepoint(
    int pc, [
    List<Location> live = const [],
    Iterable<int> storage = const [],
  ]) {
    var slots = storage.isEmpty ? null : storage.toList();
    List<int>? registers;
    for (final at in live) {
      if (at.isRegister) {
        final index = _bank.indexOf(at.register);
        assert(index >= 0);
        (registers ??= []).add(index);
      } else {
        (slots ??= []).add(_distance(at.slot!));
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

  /// The registers that a frame can save, in the order of their words from
  /// the frame record down or up. One of two words is there twice.
  required final List<int> bank,
  required final List<int> wordArguments,
  required final List<int> floatingArguments,

  /// Receives the address of an indirect result.
  required final int resultArea,

  /// Receives what a trampoline adds to the arguments of C.
  required final int context,
  required final List<int> wordResults,
  required final List<int> floatingResults,

  /// What a call takes of the outgoing area for the callee's own use, if each
  /// argument has a place by its position, whichever bank it is in.
  final int? homeWords,

  /// Input and clobber registers of an integer division. A product of two
  /// words has its lower and upper word there.
  final ({int quotient, int remainder})? division,

  /// Addition and multiplication can read one source directly from memory.
  final bool memoryArithmetic = false,

  /// What [compareExchange] does to registers: how many it can change, as
  /// [CallSignature.changes] counts them, which arguments it leaves as they
  /// are, and whether its instructions always stand in the place of the call.
  required final ({int changes, Set<int> kept, bool inPlace}) exchange,

  /// Most operations write their result over an operand.
  final bool overwrites = false,
}) {
  /// The registers left to a function that may change [count] of them.
  RegisterFile first(int count) {
    assert(!words.take(count).any(preserves), 'Its callers rely on these.');
    return RegisterFile(
      words: words.sublist(0, count),
      doubles: const [],
      preserved: const [],
      preservedDoubles: const [],
      bank: const [],
      wordArguments: wordArguments,
      floatingArguments: const [],
      resultArea: resultArea,
      context: context,
      wordResults: wordResults,
      floatingResults: const [],
      memoryArithmetic: memoryArithmetic,
      exchange: exchange,
      homeWords: homeWords,
    );
  }

  bool preserves(int register) =>
      preserved.contains(register) || preservedDoubles.contains(register);

  /// Whether a call with [signature] leaves [register] as it was.
  bool keeps(int register, CallSignature signature) =>
      preserves(register) ||
      switch (signature.changes) {
        final count? => !words.take(count).contains(register),
        null => false,
      };

  /// Whether [op] leaves the function for another, which takes a frame.
  bool links(WordOp op) =>
      op is CallOp && !(exchange.inPlace && _exchanges(op));

  /// Whether the call [op] leaves [value] in [register].
  bool leaves(CallOp op, ValueId value, int register) {
    if (keepsAny(op, register)) return true;
    if (!_exchanges(op)) return false;
    final argument = wordArguments.indexOf(register);
    return exchange.kept.contains(argument) && op.arguments[argument] == value;
  }

  /// Whether the call [op] leaves [register] whatever it has.
  bool keepsAny(CallOp op, int register) => keeps(
    register,
    _exchanges(op) ? .new(changes: exchange.changes) : _signatureOf(op),
  );

  /// Whether the callee of [op] changes less than the convention of C allows.
  bool spares(CallOp op) => _exchanges(op) || _signatureOf(op).changes != null;

  /// The operands of [op] in whose register its result takes no move.
  List<ValueId> overwritten(WordOp op) => switch (op) {
    CopyI64(:final value) => [value],
    _ when !overwrites => const [],
    BinaryF64(operation: .add || .multiply, :final left, :final right) => [
      left,
      right,
    ],
    BinaryF64(:final left) ||
    BinaryLanes(:final left) ||
    JoinWords(:final left) ||
    ShuffleLanes(:final left) ||
    SubI64(:final left) ||
    ShiftLeftI64(:final left) ||
    ShiftRightByI64(:final left) => [left],
    ShiftRightI64(:final value) ||
    RotateRightI64(:final value) ||
    RotateRightI32(:final value) ||
    SwapBytesI64(:final value) => [value],
    AndI64(:final left, :final right) ||
    OrI64(:final left, :final right) ||
    XorI64(:final left, :final right) ||
    MulI64(:final left, :final right) => [left, right],
    SelectLanes(:final ifTrue, :final ifFalse) => [ifTrue, ifFalse],
    HighLanes(:final value) ||
    SwapLanes(:final value) ||
    ShiftLanes(:final value) => [value],
    _ => const [],
  };

  /// Whether [op] takes no more instructions if [input] is in a slot: the load
  /// replaces a move, or arithmetic reads it there.
  bool readsSlot(WordOp op, ValueId input) => switch (op) {
    CopyI64() || CallDirect() || CallAddress() => true,
    AddI64() ||
    SubI64() ||
    MulI64() ||
    AndI64() ||
    OrI64() ||
    XorI64() ||
    CompareI64() => memoryArithmetic,
    BinaryF64(:final right) => memoryArithmetic && input == right,
    _ => false,
  };

  /// The operand of [op] that has to leave the register of the result first, if
  /// it is there.
  ValueId? readLate(WordOp op) => switch (op) {
    BinaryF64(operation: .subtract || .divide, :final left, :final right)
        when overwrites && left != right =>
      right,
    _ => null,
  };

  ValueId? _partner(WordOp op) => switch (op) {
    CopyI64(:final value) => value,
    BinaryF64(:final left) || BinaryLanes(:final left) when overwrites => left,
    _ => null,
  };

  /// Where the arguments of a call lie that passes nothing but words, by their
  /// number.
  late final _wordPlaces = <int, List<Location>>{};

  /// Where a caller puts [count] arguments. The last ones are the address of
  /// an indirect result and the context.
  List<Location> arguments(int count, CallSignature signature) =>
      signature.doubles.isEmpty && _hidden(signature) == 0
      ? _wordPlaces[count] ??= _argumentPlaces(count, signature)
      : _argumentPlaces(count, signature);

  List<Location> _argumentPlaces(int count, CallSignature signature) => [
    if (homeWords != null)
      for (var i = 0; i < count - _hidden(signature); i++)
        _positioned(
          signature.indirectResult ? i + 1 : i,
          floating: signature.doubles.contains(i),
        )
    else
      ..._places(
        [
          for (var i = 0; i < count - _hidden(signature); i++)
            signature.doubles.contains(i),
        ],
        signature.indirectResult
            ? wordArguments.where((r) => r != resultArea)
            : wordArguments,
        floatingArguments,
      ),
    if (signature.indirectResult) .inRegister(resultArea),
    if (signature.context) .inRegister(context),
  ];

  Location _positioned(int slot, {required bool floating}) {
    final bank = floating ? floatingArguments : wordArguments;
    return slot < bank.length ? .inRegister(bank[slot]) : .outgoing(slot);
  }

  static int _hidden(CallSignature signature) =>
      (signature.indirectResult ? 1 : 0) + (signature.context ? 1 : 0);

  /// Where a caller finds the results.
  List<Location> results(CallSignature signature) =>
      signature.resultLanes.isEmpty
      ? [
          .inRegister(
            (signature.returnsDouble ? floatingResults : wordResults).first,
          ),
        ]
      : _places(
          [for (final lane in signature.resultLanes) lane == .floating],
          wordResults,
          floatingResults,
        );

  /// Consumes each bank in order, then words of the outgoing area.
  static List<Location> _places(
    List<bool> banks,
    Iterable<int> words,
    List<int> doubles,
  ) {
    final free = (words.iterator, doubles.iterator);
    var area = 0;
    return [
      for (final floating in banks)
        if (floating ? free.$2 : free.$1 case final bank when bank.moveNext())
          .inRegister(bank.current)
        else
          .outgoing(area++),
    ];
  }
}
