import 'dart:math' show max, min;

import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_object/dartc_object.dart'
    show Fragment, FrameExit, Safepoint;

import 'moves.dart' show Move;

part 'cold_calls.dart';
part 'frame_bounds.dart';
part 'frame_split.dart';
part 'held.dart';
part 'loop_order.dart';
part 'products.dart';
part 'updates.dart';
part 'uses.dart';
part 'registers.dart';
part 'storage.dart';

/// Where each value of [function] is kept. Constants are made where they are
/// used, and a comparison used only by the next selection or branch is made
/// there, so neither has a place. With `frameRoots`, every live root at a
/// collecting call stays in its own frame, even across a native stack.
base class RegisterAllocation(
  final LirFunction function,
  final RegisterFile _file, {
  Map<String, int> isolated = const {},
  int? isolate,
  bool Function(int, AccessWidth)? direct,
  bool immediateCopies = false,
  bool frameRoots = false,
}) {
  late final registers = switch (function.signature.changes) {
    final count? => _file.first(count),
    null => _file,
  };
  late final blockParameters = {
    for (final block in function.blocks) block.id: block.parameters,
  };
  late final _blocks = {for (final b in function.blocks) b.id: b};
  final constants = <ValueId, int>{};
  final comparisons = <ValueId, CompareI64>{};
  late final Map<ValueId, int> displacements;
  final locations = <ValueId, Location>{};
  late final _coldBlocks = {
    for (final b in function.blocks)
      if (b.cold) b.id,
  };
  late final doubles = {
    for (final i in function.signature.doubles) function.parameters[i],
  };

  /// What a throw through this frame restores: the saved registers, which
  /// lie [distance] bytes below the frame record, and [frame], the distance
  /// from there to the stack pointer.
  FrameExit frameExit({required int distance, required int frame}) {
    final bank = [...registers.preserved, ...registers.preservedDoubles];
    return (
      saved: saved.fold(0, (mask, r) => mask | 1 << bank.indexOf(r)),
      distance: distance,
      frame: frame,
    );
  }

  /// Calls that can return directly where the caller returns.
  final tailCalls = <ValueId>{};

  /// Where the parameters arrive.
  late final List<Location> incoming = [
    for (final at in registers.arguments(
      function.parameters.length,
      function.signature,
    ))
      at.received,
  ];

  /// The results after the first that each call's lanes read, by index.
  final _lanes = <ValueId, Map<int, ValueId>>{};

  /// The value that holds result [index] of [call], if one does.
  ValueId? laneOf(ValueId call, int index) =>
      index == 0 ? call : _lanes[call]?[index];

  /// Values that hold a heap reference or null.
  final references = <ValueId>{};

  /// References live across a collecting call, in slots and preserved words.
  final safepoints = <ValueId, List<Location>>{};

  /// Where the storage of the frame holds references at each of those calls.
  final traced = <ValueId, Set<int>>{};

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
      // Forming an address beyond this takes the link register on ARM64.
      incoming.length > 4096 ||
      saved.isNotEmpty ||
      slots != 0 ||
      bufferBytes != 0;

  final _uses = <ValueId, int>{};
  late var _nextBlock = function.blockLimit;
  final _start = <BlockId, int>{}, _end = <BlockId, int>{};
  final _origin = <ValueId, BlockId>{};
  final _intervals = <ValueId, (int, int)>{};
  final _calls = <ValueId>{};
  final _preserve = <ValueId>{};

  /// The values that each call in a cold block interrupts, the calls that
  /// interrupt each value and the slot for a value that they change.
  final _interrupted =
      <ValueId, ({CallSignature signature, List<ValueId> live})>{};
  final _interruptions = <ValueId, List<CallSignature>>{};
  final _shelves = <ValueId, int>{};
  late final _reads = _countReads();
  final _lastRead = <BlockId, Map<ValueId, int>>{};
  late final _acrossBlocks = _blocksAcrossCalls();
  late final _liveIn = <BlockId, Set<ValueId>>{
    for (final block in function.blocks) block.id: {},
  };
  final _hints = <ValueId, int>{};
  final _divides = <int>[];

  /// The values passed to or from each value along edges.
  final _partners = <ValueId, List<ValueId>>{};
  final _loopUpdates = <ValueId>{};

  /// The loop parameter that each value supplies for the next trip.
  final _nextTrips = <ValueId, ValueId>{};

  this {
    _references();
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
          if (op.traced.isNotEmpty) {
            _traceFrom(block, id, [
              for (final at in op.traced) bufferBytes + at,
            ]);
          }
          bufferBytes += (op.bytes + 7) & -8;
        }
      }
    }
    // A callee can read storage borrowed from this frame until it returns.
    if (buffers.isNotEmpty) tailCalls.clear();
    _live();
    final inFrame = frameRoots && calls && references.isNotEmpty
        ? <ValueId>{}
        : null;
    final roots = _liveAtCalls(inFrame);
    _hint();
    _scan(inFrame);
    for (final MapEntry(key: id, value: values) in roots.entries) {
      safepoints[id] = [
        for (final value in values) _shelfOf(value) ?? locations[value]!,
      ];
    }
  }

  /// A block parameter holds a reference when any edge supplies one.
  void _references() {
    references.addAll([
      for (final i in function.signature.references) function.parameters[i],
    ]);
    for (var changed = true; changed;) {
      final before = references.length;
      for (final block in function.blocks) {
        var lanes = const <Lane>[];
        for (final (id, operation) in block.definitions) {
          if (operation
              case CallDirect(:final signature) ||
                  CallAddress(abi: final signature?)) {
            lanes = signature.resultLanes;
          }
          if (switch (operation) {
            LoadReference() || ObjectAddress() => true,
            CallDirect(:final signature) ||
            CallAddress(abi: final signature?) => signature.returnsReference,
            ResultLane(:final index) => lanes[index].traced,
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
  Map<ValueId, List<ValueId>> _liveAtCalls(Set<ValueId>? inFrame) {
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
          _interrupt(block, id, operation, live);
          if (operation.effects.collects) {
            final at = live.where(references.contains).toList();
            roots[id] = at;
            inFrame?.addAll(at);
          }
        }
        if (needed(id, operation)) {
          live.addAll(operation.inputs.expand(_read));
        }
      }
    }
    return roots;
  }

  /// How often [value] is used.
  int uses(ValueId value) => _uses[value] ?? 0;

  /// Whether this definition needs its operands here. Calls, writes and
  /// explicit keeps matter even when their result is unused. Constants
  /// and folded comparisons are evaluated at their uses. A lane has its
  /// value since the call.
  bool needed(ValueId id, WordOp op) =>
      op.effects.result == .none ||
      op.effects.writes.isNotEmpty ||
      uses(id) != 0 &&
          op is! ResultLane &&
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
    if (op is MultiplyHighI64) {
      _divides.add(position);
      _hints[id] = bank.remainder;
      return;
    }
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
      var returned = 0;
      for (final parameter in block.parameters) {
        _origin[parameter] = block.id;
        if (uses(parameter) > 0) _extend(parameter, _start[block.id]!);
      }
      for (final (i, (id, operation)) in block.definitions.indexed) {
        _origin[id] = block.id;
        if (operation is CallOp) returned = position + 1;
        if (operation is ResultLane && uses(id) != 0) _extend(id, returned);
        if (operation is CallOp && !tailCalls.contains(id)) {
          _calls.add(id);
          if (operation case CallDirect(collects: true, :final capture)) {
            final bank = registers.preserved;
            for (final r
                in capture == null ? bank : capture.map((i) => bank[i])) {
              if (!saved.contains(r)) saved.add(r);
            }
          }
        }
        if (needed(id, operation)) {
          if (operation is UnsignedDivideI64 || operation is MultiplyHighI64) {
            _divide(block.definitions, i, position);
          }
          for (final value in operation.inputs.expand(_read)) {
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
      Jump() || Catch() => const <ValueId>[],
    },
    for (final edge in end.edges) ...edge.arguments.expand(_read),
  ];

  /// Propagate ABI preferences to incoming arguments. A back edge can
  /// also give a loop parameter its register, saving a move per iteration.
  void _hint() {
    for (final (i, at) in incoming.indexed) {
      if (at.isRegister) _hints[function.parameters[i]] = at.register;
    }
    for (final block in function.blocks) {
      if (registers.memoryArithmetic) _memoryOperands(block.definitions);
      for (final (id, operation) in block.definitions) {
        if (registers._partner(operation) case final value?) {
          (_partners[id] ??= []).add(value);
        }
        if (operation
            case CallDirect(:final arguments, :final signature) ||
                CallAddress(:final arguments, abi: final signature?)) {
          for (final (i, at) in registers.results(signature).indexed) {
            if (laneOf(id, i) case final lane? when at.isRegister) {
              _hints[lane] = at.register;
            }
          }
          for (final (i, at)
              in registers.arguments(arguments.length, signature).indexed) {
            if (at.isRegister) {
              _hints.putIfAbsent(arguments[i], () => at.register);
            }
          }
        }
      }
      if (block.end case Return(:final inputs)) {
        for (final (i, at) in registers.results(function.signature).indexed) {
          if (at.isRegister) _hints[inputs[i]] = at.register;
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
          if (_start[edge.block]! <= _start[block.id]!) {
            _nextTrips[argument] = parameter;
          }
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

  /// Where [value] is without a register. A word that came on the stack can
  /// stay there. A stack map names references only below the frame record.
  Location _memoryFor(ValueId value, List<ValueId> active) {
    final i = references.contains(value)
        ? -1
        : function.parameters.indexOf(value);
    return i >= 0 && !incoming[i].isRegister
        ? incoming[i]
        : .inSlot(_slotFor(value, active));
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
    if (last == null || (_reads[last] ?? 0) >= (_reads[value] ?? 0))
      return null;
    final taken = register(last);
    if (holders.any((o) => o != last && register(o) == taken)) return null;
    if (_shelves.remove(last) case final slot?) {
      locations[last] = .inSlot(slot);
      return taken;
    }
    final (start, end) = _intervals[last]!;
    locations[last] = _memoryFor(last, [
      for (final MapEntry(key: other, value: (s, e)) in _intervals.entries)
        if (other != last && s <= end && start <= e) other,
    ]);
    return taken;
  }

  /// The slot [value] lives in, if any.
  int? _slotOf(ValueId value) => _shelves[value] ?? locations[value]?.slot;

  List<ValueId> _scanOrder() {
    // A value takes the same place whatever its number, if it is passed.
    final passed = {for (final (i, p) in function.parameters.indexed) p: i};
    int rank(ValueId v) => passed[v] ?? passed.length + v.index;
    return _intervals.keys.toList()..sort((a, b) {
      final byStart = _intervals[a]!.$1.compareTo(_intervals[b]!.$1);
      if (byStart != 0) return byStart;
      // Give a block parameter with an incoming register the first
      // chance to keep it. A literal can be written anywhere.
      bool incoming(ValueId v) =>
          _partners[v]?.any(_hints.containsKey) ?? false;
      final x = incoming(a), y = incoming(b);
      if (x != y) return x ? -1 : 1;
      return rank(a).compareTo(rank(b));
    });
  }

  /// Gives each live value a register for its whole interval, or a slot.
  /// Values live across a call can use preserved registers unless their
  /// frame must describe them after control has passed to a native caller.
  void _scan(Set<ValueId>? slotRoots) {
    final active = <ValueId>[];
    var division = 0;
    for (final value in _scanOrder()) {
      if (locations.containsKey(value)) continue;
      final (start, end) = _intervals[value]!;
      active.removeWhere((other) => _intervals[other]!.$2 < start);
      if (slotRoots?.contains(value) == true) {
        locations[value] = .inSlot(_slotFor(value, active));
        active.add(value);
        continue;
      }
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
      final pool = crosses
          ? preserved
          : (floating ? registers.doubles : registers.words);
      final register =
          (_interruptions.containsKey(value) && !crosses
              ? _interruptedRegister(value, pool, preserved, busy)
              : _registerFor(value, pool, busy)) ??
          (crosses && !local
              ? _shareRegister(value, pool, fixed, active)
              : null) ??
          _evict(
            value,
            pool.where((r) => !fixed.contains(r)),
            active.where(holds),
          );
      if (register == null) {
        locations[value] = _memoryFor(value, active);
      } else {
        _take(value, register, active);
      }
      active.add(value);
    }
    saved.sort();
  }

  /// Keeps [value] in [register], which the function saves if its caller
  /// needs it, and gives it a slot if a cold call changes the register.
  void _take(ValueId value, int register, List<ValueId> active) {
    locations[value] = .inRegister(register);
    if (registers.preserves(register)) {
      if (!saved.contains(register)) saved.add(register);
    } else if (_losses(value, register) != 0) {
      _shelves[value] = _slotFor(value, active);
    }
  }
}
