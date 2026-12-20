import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_object/dartc_object.dart' show Safepoint;

part 'frame_bounds.dart';
part 'loop_order.dart';
part 'updates.dart';
part 'registers.dart';

/// Where a value is kept for all of its life: a register, or a slot of the
/// frame.
extension type const Location._(int _code) {
  const factory inRegister(int number) = Location._;
  factory inSlot(int index) => Location._(-1 - index);

  bool get isRegister => _code >= 0;
  int get register => _code;
  int get slot => -1 - _code;
}

/// Where each value of [function] is kept. Constants are made where they are
/// used, and a comparison used only by the next selection or branch is made
/// there, so neither has a place.
base class RegisterAllocation(
  final LirFunction function,
  final RegisterFile registers, {
  Map<String, int> isolated = const {},
  int? isolate,
  bool Function(int, AccessWidth)? direct,
  bool immediateCopies = false,
}) {
  late final blockParameters = {
    for (final block in function.blocks) block.id: block.parameters,
  };
  final constants = <ValueId, int>{};
  final comparisons = <ValueId, CompareI64>{};
  late final Map<ValueId, int> displacements;
  final locations = <ValueId, Location>{};
  late final doubles = {
    for (final i in function.signature.doubles) function.parameters[i],
  };

  /// Calls that can return directly in the caller's result register.
  final tailCalls = <ValueId>{};

  /// Values that hold a heap reference or null.
  final references = <ValueId>{};

  /// References live across a collecting call, in slots and preserved words.
  final safepoints = <ValueId, List<Location>>{};

  /// The preserved registers that the function uses.
  final saved = <int>[];
  var slots = 0;
  final buffers = <ValueId, int>{};
  var bufferBytes = 0, outgoingBytes = 0;
  bool get calls => _calls.isNotEmpty;
  bool _addressesFrame = false;
  bool get needsFrame =>
      calls ||
      _addressesFrame ||
      saved.isNotEmpty ||
      slots != 0 ||
      bufferBytes != 0;

  final _uses = <ValueId, int>{};
  final _start = <BlockId, int>{}, _end = <BlockId, int>{};
  final _origin = <ValueId, BlockId>{};
  final _intervals = <ValueId, (int, int)>{};
  final _calls = <ValueId>{};
  final _preserve = <ValueId>{};
  Set<ValueId>? _slotRoots;
  final _lastRead = <BlockId, Map<ValueId, int>>{};
  late final _liveIn = <BlockId, Set<ValueId>>{
    for (final block in function.blocks) block.id: {},
  };
  final _hints = <ValueId, int>{};
  final _divides = <int>[];

  /// The values passed to or from each value along edges.
  final _partners = <ValueId, List<ValueId>>{};
  final _loopUpdates = <ValueId>{};

  this {
    _count(immediateCopies);
    bufferBytes = outgoingBytes;
    displacements = direct == null || isolated.isEmpty
        ? const {}
        : directBases(function, (symbol) => isolated[symbol], direct);
    for (final block in function.blocks) {
      for (final (id, op) in block.definitions) {
        if (op is DataAddress &&
            (isolated[op.symbol] == 0 || displacements.containsKey(id))) {
          locations[id] = .inRegister(isolate!);
        }
        if (op is StackSpace && uses(id) != 0) {
          buffers[id] = bufferBytes;
          bufferBytes += (op.bytes + 7) & -8;
        }
      }
    }
    // A callee can read storage borrowed from this frame until it returns.
    if (buffers.isNotEmpty) tailCalls.clear();
    _references();
    _live();
    final roots = _liveAtCalls();
    _hint();
    _scan();
    _mapSafepoints(roots);
  }

  /// A block parameter holds a reference when any edge supplies one.
  void _references() {
    references.addAll([
      for (final i in function.signature.references) function.parameters[i],
    ]);
    for (var changed = true; changed;) {
      final before = references.length;
      for (final block in function.blocks) {
        for (final (id, operation) in block.definitions) {
          if (switch (operation) {
            LoadReference() || ObjectAddress() => true,
            CallDirect(:final signature) => signature.returnsReference,
            CopyI64(:final value) => references.contains(value),
            SelectI64(:final ifTrue, :final ifFalse) =>
              references.contains(ifTrue) || references.contains(ifFalse),
            _ => false,
          }) {
            references.add(id);
          }
        }
        for (final edge in block.end.edges) {
          for (final (i, argument) in edge.arguments.indexed) {
            if (references.contains(argument)) {
              references.add(blockParameters[edge.block]![i]);
            }
          }
        }
      }
      changed = references.length != before;
    }
  }

  /// The same backwards walk identifies words to preserve at every call
  /// and reference roots at collecting calls. An interval can span an
  /// unrelated branch in which the value is never live.
  Map<ValueId, List<ValueId>> _liveAtCalls() {
    final roots = <ValueId, List<ValueId>>{};
    if (!calls) return roots;
    for (final block in function.blocks) {
      final live = {
        for (final edge in block.end.edges) ..._liveIn[edge.block]!,
        ..._transferReads(block.end),
      };
      for (final (id, operation) in block.definitions.reversed) {
        live.remove(id);
        if (_calls.contains(id)) {
          _preserve.addAll(live);
          if (operation
              case CallDirect(collects: true) || CallAddress(collects: true)) {
            roots[id] = live.where(references.contains).toList();
            // A suspended call can resume the stack walk after this
            // callee has returned. Its registers are no longer available.
            if (operation is CallDirect && operation.capture == null) {
              (_slotRoots ??= {}).addAll(roots[id]!);
            }
          }
        }
        if (needed(id, operation)) {
          live.addAll(operandsOf(operation).expand(_read));
        }
      }
    }
    return roots;
  }

  void _mapSafepoints(Map<ValueId, List<ValueId>> roots) {
    for (final MapEntry(key: id, value: values) in roots.entries) {
      safepoints[id] = [for (final value in values) locations[value]!];
    }
  }

  /// How often [value] is used.
  int uses(ValueId value) => _uses[value] ?? 0;

  /// Whether this definition needs its operands here. Calls, writes and
  /// explicit keeps matter even when their result is unused. Constants
  /// and folded comparisons are evaluated at their uses.
  bool needed(ValueId id, WordOp op) =>
      op is CallDirect ||
      op is CallAddress ||
      op is StoreWord ||
      op is ReleaseWord ||
      op is SpinHint ||
      op is RetainReference ||
      uses(id) != 0 &&
          !constants.containsKey(id) &&
          !comparisons.containsKey(id) &&
          (op is! DataAddress || !displacements.containsKey(id));

  /// The values that using [value] reads from places.
  Iterable<ValueId> _read(ValueId value) {
    if (constants.containsKey(value)) return const [];
    if (comparisons[value] case CompareI64(:final left, :final right)) {
      return [..._read(left), ..._read(right)];
    }
    return [value];
  }

  void _count(bool immediateCopies) {
    void use(ValueId value) => _uses[value] = uses(value) + 1;
    final tests = <ValueId, int>{};
    void test(ValueId v) => tests[v] = (tests[v] ?? 0) + 1;
    for (final block in function.blocks) {
      if ((block.definitions.lastOrNull, block.end)
          case (
            (final id, CallDirect(:final signature)),
            Return(:final value, rest: []),
          )
          when id == value &&
              registers.result(signature) ==
                  registers.result(function.signature)) {
        tailCalls.add(id);
      }
      for (final (id, operation) in block.definitions) {
        if (_producesDouble(operation)) doubles.add(id);
        if (operation is FrameAddress) _addressesFrame = true;
        if (operation is StackArguments && operation.outgoing > outgoingBytes) {
          outgoingBytes = operation.outgoing;
        }
        if (operation is SelectI64) test(operation.condition);
        operandsOf(operation).forEach(use);
      }
      switch (block.end) {
        case Return(:final inputs):
          inputs.forEach(use);
        case Branch(:final condition):
          test(condition);
          use(condition);
        case Jump():
          break;
      }
      for (final edge in block.end.edges) {
        edge.arguments.forEach(use);
      }
    }
    // A sign test needs only the original word. Keep that word live in
    // place of a boolean when every observer can test its sign directly.
    for (final block in function.blocks) {
      final tested = {
        for (final (_, operation) in block.definitions)
          if (operation case SelectI64(:final condition)) condition,
        if (block.end case Branch(:final condition)) condition,
      };
      for (final (id, operation) in block.definitions) {
        if (operation case ConstI64(:final bits)) constants[id] = bits;
        // Some targets can store a literal directly or synthesize a
        // single-bit mask with the index alone.
        if (immediateCopies && operation is CopyI64) {
          if (constants[operation.value] case final bits?) constants[id] = bits;
        }
        if (operation is CompareI64 &&
            (uses(id) == 1 && tested.contains(id) ||
                operation is SignedLessI64 &&
                    constants[operation.right] == 0 &&
                    tests[id] == uses(id))) {
          comparisons[id] = operation;
        }
      }
    }
  }

  void _extend(ValueId value, int position) {
    final (start, end) = _intervals[value] ?? (position, position);
    _intervals[value] = (
      position < start ? position : start,
      position > end ? position : end,
    );
  }

  void _divide(List<(ValueId, WordOp)> defs, int i, int position) {
    final bank = registers.division;
    if (bank == null) return;
    final (id, op) = defs[i];
    final divisor = constants[(op as UnsignedDivideI64).right];
    if (divisor != null && divisor > 0 && divisor & (divisor - 1) == 0) return;
    _divides.add(position);
    _hints[id] = bank.quotient;
    if (remainder(defs, i) case final result?) {
      _hints[result] = bank.remainder;
    }
  }

  /// Numbers each point of the function and finds where each value is live.
  void _live() {
    var position = 0;
    for (final block in function.blocks) {
      final reads = _lastRead[block.id] = {};
      _start[block.id] = position++;
      for (final parameter in block.parameters) {
        _origin[parameter] = block.id;
        if (uses(parameter) > 0) _extend(parameter, _start[block.id]!);
      }
      for (final (i, (id, operation)) in block.definitions.indexed) {
        _origin[id] = block.id;
        if ((operation is CallDirect || operation is CallAddress) &&
            !tailCalls.contains(id)) {
          _calls.add(id);
          if (operation
              case CallDirect(collects: true) || CallAddress(collects: true)) {
            if (operation case CallDirect(:final capture)) {
              final bank = registers.preserved;
              for (final r
                  in capture == null ? bank : capture.map((i) => bank[i])) {
                if (!saved.contains(r)) saved.add(r);
              }
            }
          }
        }
        if (needed(id, operation)) {
          if (operation is UnsignedDivideI64) {
            _divide(block.definitions, i, position);
          }
          for (final value in operandsOf(operation).expand(_read)) {
            reads[value] = position;
            _extend(value, position);
          }
          if (uses(id) != 0) _extend(id, position + 1);
        }
        position += 2;
      }
      for (final value in _transferReads(block.end)) {
        reads[value] = position;
        _extend(value, position);
      }
      _end[block.id] = position++;
    }
    final liveIn = _liveIn;
    for (final block in function.blocks) {
      final id = block.id;
      liveIn[id]!.addAll(_lastRead[id]!.keys.where((v) => _origin[v] != id));
    }
    // Each pair (block, value) can enter a live set only once.
    for (var changed = true; changed;) {
      changed = false;
      for (final block in function.blocks.reversed) {
        final id = block.id, end = _end[block.id]!;
        for (final edge in block.end.edges) {
          for (final value in liveIn[edge.block]!) {
            if (_lastRead[id]![value] == end) continue;
            _lastRead[id]![value] = end;
            _extend(value, end);
            if (_origin[value] != id && liveIn[id]!.add(value)) {
              changed = true;
            }
          }
        }
      }
    }
    for (final block in function.blocks) {
      for (final value in liveIn[block.id]!) {
        _extend(value, _start[block.id]!);
      }
    }
  }

  Iterable<ValueId> _transferReads(Transfer end) => [
    ...switch (end) {
      Return(:final inputs) => inputs.expand(_read),
      Branch(:final condition) => _read(condition),
      Jump() => const <ValueId>[],
    },
    for (final edge in end.edges) ...edge.arguments.expand(_read),
  ];

  /// Propagate ABI preferences to incoming arguments. A back edge can
  /// also give a loop parameter its register, saving a move per iteration.
  void _hint() {
    for (final (parameter, register) in registers.arguments(
      function.parameters,
      function.signature,
    )) {
      _hints[parameter] = register;
    }
    for (final block in function.blocks) {
      if (registers.memoryArithmetic) _memoryOperands(block.definitions);
      for (final (id, operation) in block.definitions) {
        if (operation is CopyI64) {
          (_partners[id] ??= []).add(operation.value);
        }
        if (operation
            case CallDirect(:final arguments, :final signature) ||
                CallAddress(:final arguments, abi: final signature?)) {
          _hints[id] = registers.result(signature);
          for (final (argument, register) in registers.arguments(
            arguments,
            signature,
          )) {
            _hints.putIfAbsent(argument, () => register);
          }
        }
      }
      if (block.end case Return(:final value, :final rest)) {
        if (rest.isEmpty) {
          _hints[value] = registers.result(function.signature);
        } else {
          final results = registers.results(function.signature);
          for (final (i, v) in block.end.inputs.indexed) {
            _hints[v] = results[i];
          }
        }
      }
    }
    // A value updated in just one arm reaches the header through a
    // join. Prefer the header's register before allocating that join.
    final back = <ValueId, ValueId>{};
    for (final block in function.blocks.reversed) {
      for (final edge in block.end.edges) {
        for (final (i, argument) in edge.arguments.indexed) {
          final parameter = blockParameters[edge.block]![i];
          final partners = _partners[argument] ??= [];
          partners.add(parameter);
          if (back[parameter] case final header?) partners.add(header);
          (_partners[parameter] ??= []).add(argument);
          if (_hints[parameter] case final hint?
              when !_preserve.contains(parameter)) {
            _hints.putIfAbsent(argument, () => hint);
          } else if (_start[edge.block]! <= _start[block.id]!) {
            if (_preserve.contains(parameter)) back[argument] = parameter;
            if (_hints[argument] case final hint?) _hints[parameter] = hint;
            if (_preserve.contains(argument)) _loopUpdates.add(parameter);
          }
        }
      }
    }
  }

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

  /// A slot no value in [active] holds: preferably one a value passed to or
  /// from [value] along an edge holds, which leaves the edge nothing to move.
  int _slotFor(ValueId value, List<ValueId> active) {
    final busy = {for (final other in active) ?_slotOf(other)};
    final partners = [
      for (final partner in _partners[value] ?? const <ValueId>[])
        ?_slotOf(partner),
    ];
    for (final slot in [...partners, for (var s = 0; s < slots; s++) s]) {
      if (!busy.contains(slot)) return slot;
    }
    return slots++;
  }

  /// Takes a register in [pool] from the value among [holders] that ends
  /// last, after [value], and is used less often, and moves it to a slot.
  /// The value read again sooner keeps a register, unless that costs more
  /// accesses to memory than it saves.
  int? _evict(ValueId value, Iterable<int> pool, Iterable<ValueId> holders) {
    int? register(ValueId v) => switch (locations[v]!) {
      final at when at.isRegister && pool.contains(at.register) => at.register,
      _ => null,
    };
    ValueId? last;
    var latest = _intervals[value]!.$2;
    for (final other in holders) {
      if (register(other) != null && _intervals[other]!.$2 > latest) {
        (last, latest) = (other, _intervals[other]!.$2);
      }
    }
    if (last == null || uses(last) >= uses(value)) return null;
    final taken = register(last);
    if (holders.any((o) => o != last && register(o) == taken)) return null;
    final (start, end) = _intervals[last]!;
    locations[last] = .inSlot(
      _slotFor(last, [
        for (final MapEntry(key: other, value: (s, e)) in _intervals.entries)
          if (other != last && s <= end && start <= e) other,
      ]),
    );
    return taken;
  }

  /// The slot [value] lives in, if any.
  int? _slotOf(ValueId value) => switch (locations[value]) {
    final at? when !at.isRegister => at.slot,
    _ => null,
  };

  /// Gives each live value a register for its whole interval, or a slot.
  /// Values live across a call get a preserved register.
  void _scan() {
    final order = _intervals.keys.toList()
      ..sort((a, b) {
        final byStart = _intervals[a]!.$1.compareTo(_intervals[b]!.$1);
        if (byStart != 0) return byStart;
        // Give a block parameter with an incoming register the first
        // chance to keep it. A literal can be written anywhere.
        bool incoming(ValueId v) =>
            _partners[v]?.any(_hints.containsKey) ?? false;
        final x = incoming(a), y = incoming(b);
        if (x != y) return x ? -1 : 1;
        return a.index.compareTo(b.index);
      });
    final active = <ValueId>[];
    var division = 0;
    for (final value in order) {
      if (locations.containsKey(value)) continue;
      final (start, end) = _intervals[value]!;
      active.removeWhere((other) => _intervals[other]!.$2 < start);
      // Other arms can keep an incoming value live past this block.
      // A local definition may reuse it after the last read on this path.
      // Values flowing to a successor are live through the transfer.
      final block = _origin[value]!;
      final local = _start[block]! <= start && end <= _end[block]!;
      // Starts are sorted. A value can use the ABI return register
      // after a division even when earlier values needed other places.
      while (division < _divides.length && _divides[division] < start) {
        division++;
      }
      bool holds(ValueId other) =>
          !local ||
          _origin[other] == block ||
          (_lastRead[block]![other] ?? -1) >= start;
      final fixed = division < _divides.length && _divides[division] <= end
          ? [registers.division!.quotient, registers.division!.remainder]
          : const <int>[];
      final busy = {
        ...fixed,
        for (final other in active)
          if (holds(other))
            if (locations[other]! case final at when at.isRegister) at.register,
      };
      final crosses = _preserve.contains(value);
      final floating = doubles.contains(value);
      final preserved = floating
          ? registers.preservedDoubles
          : registers.preserved;
      final pool = _slotRoots?.contains(value) == true
          ? const <int>[]
          : crosses
          ? preserved
          : (floating ? registers.doubles : registers.words);
      final register =
          _registerFor(value, pool, busy) ??
          _evict(
            value,
            pool.where((r) => !fixed.contains(r)),
            active.where(holds),
          );
      if (register == null) {
        locations[value] = .inSlot(_slotFor(value, active));
      } else {
        locations[value] = .inRegister(register);
        if (preserved.contains(register) && !saved.contains(register)) {
          saved.add(register);
        }
      }
      active.add(value);
    }
    saved.sort();
  }

  /// Prefer an ABI argument or result, then an assigned neighbour on an
  /// edge. Either choice saves a move only if the register is available.
  int? _registerFor(ValueId value, List<int> pool, Set<int> busy) {
    bool available(int r) => pool.contains(r) && !busy.contains(r);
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
