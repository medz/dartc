/// Gives the values of a function in LIR their registers and places in the
/// frame.
library;

import 'dart:math' show max, min;
import 'dart:typed_data';

import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_object/dartc_object.dart'
    show Fragment, FrameExit, Safepoint;

import 'moves.dart';

part 'src/cold_calls.dart';
part 'src/frame_bounds.dart';
part 'src/frame_split.dart';
part 'src/handlers.dart';
part 'src/held.dart';
part 'src/loop_order.dart';
part 'src/products.dart';
part 'src/recolor.dart';
part 'src/updates.dart';
part 'src/uses.dart';
part 'src/registers.dart';
part 'src/storage.dart';

/// Where each value of [function] is kept. Constants are made where they are
/// used, and a comparison used only by the next selection or branch is made
/// there, so neither has a place. With `frameRoots`, every live root at a
/// collecting call stays in its own frame, even across a native stack. With
/// [storesMakeFrames], a store can take the space of a frame. Where
/// [flagsStay], choices in a row on one condition test it once.
base class RegisterAllocation(
  final LirFunction function,
  final RegisterFile _file, {
  Map<String, int> isolated = const {},
  int? isolate,
  bool Function(int, AccessWidth)? direct,
  bool Function(int, List<int>)? directPays,
  bool immediateCopies = false,
  bool floatingWords = false,
  bool frameRoots = false,
  final bool storesMakeFrames = false,
  final bool flagsStay = false,
}) {
  late final registers = switch (function.signature.changes) {
    final count? => _file.first(count),
    null => _file,
  };
  late final blockParameters = {
    for (final block in function.blocks) block.id: block.parameters,
  };
  late final _dominators = function.dominators;

  /// The calls in each block that can collect.
  late final _collections = {
    for (final b in function.blocks)
      if (b.definitions.any(_collects))
        b.id: [for (final (id, _) in b.definitions.where(_collects)) id],
  };
  final constants = <ValueId, int>{};
  final comparisons = <ValueId, Comparison>{};

  /// Words that the test at the end of a block compares where they are.
  final _comparedInMemory = <ValueId>{};
  late final Map<ValueId, int> displacements;

  /// The register with the address of the isolate, if the program has any.
  final int? _isolateBase = isolated.isEmpty ? null : isolate;
  final locations = <ValueId, Location>{};
  late final _coldBlocks = {
    for (final b in function.blocks)
      if (b.cold) b.id,
  };
  late final doubles = {
    for (final i in function.signature.doubles) function.parameters[i],
  };

  /// The values of sixteen bytes, whose place without a register is two slots.
  late final wide = lanesOf(function);

  /// What a throw through this frame restores: the saved registers, which
  /// lie [distance] bytes below the frame record.
  FrameExit frameExit({required int distance}) {
    var bits = 0;
    for (final (i, r) in registers.bank.indexed) {
      if (saved.contains(r)) bits |= 1 << i;
    }
    return (saved: bits, distance: distance);
  }

  /// The blocks that only a throw enters.
  late final caught = _onlyCaught(function);
  late final handlers = _handlersOf(function);

  /// Calls that can return directly where the caller returns.
  final tailCalls = <ValueId>{};

  /// Calls that never return. They need no frame, but leave one there is.
  final stops = <ValueId>{};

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
  late final Set<ValueId> framedCalls = _callsWithFrames();
  late final ValueId? entering = _storedAtEntry();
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

  /// By number, the first and last point of each block, the block of each
  /// value, and the first and last point where the value is needed, or -1.
  late final _start = Int32List(function.blockLimit);
  late final _end = Int32List(function.blockLimit);
  late final _origin = Int32List(function.valueLimit);
  late final _first = _points(), _last = _points();
  final _calls = <ValueId>{};
  final _preserve = <ValueId>{};

  /// The values that each call in a cold block interrupts, the calls that
  /// interrupt each value and the slot for a value that they change.
  final _interrupted =
      <ValueId, ({CallSignature signature, List<ValueId> live})>{};
  final _interruptions = <ValueId, List<CallSignature>>{};
  final _shelves = <ValueId, int>{};

  /// How often each value comes in a register or is passed in it.
  final _passings = <(ValueId, int), int>{};
  late final _accesses = _countAccesses();
  late final _saving = _countSaving();
  final _lastRead = <BlockId, Map<ValueId, int>>{};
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
    _count(immediateCopies, floatingWords);
    if (registers.memoryArithmetic) _compareInMemory();
    bufferBytes = outgoingBytes;
    displacements = direct == null || isolated.isEmpty
        ? const {}
        : directBases(function, (s) => isolated[s], direct, pays: directPays);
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
    _live();
    final inFrame = frameRoots && calls && references.isNotEmpty
        ? <ValueId>{}
        : null;
    final roots = _liveAtCalls(inFrame);
    _hint();
    final captured = {...saved};
    _scan(inFrame);
    final used = _Exchange(this).run();
    saved.retainWhere((r) => captured.contains(r) || used.contains(r));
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
    if (constants.containsKey(value) || _comparedInMemory.contains(value)) {
      return const [];
    }
    if (comparisons[value] case Comparison(:final left, :final right)) {
      return [..._read(left), ..._read(right)];
    }
    return [value];
  }

  Int32List _points() {
    final limit = function.valueLimit;
    return Int32List(limit)..fillRange(0, limit, -1);
  }

  void _extend(ValueId value, int position) {
    final i = value.index, start = _first[i];
    if (start < 0 || position < start) _first[i] = position;
    if (position > _last[i]) _last[i] = position;
  }

  /// A compare-exchange compares with and returns through the register of
  /// a division's quotient, so nothing else may occupy that pair there.
  void _exchangeThroughResult(ValueId id, int position) {
    final bank = registers.division;
    if (bank == null) return;
    _divides.add(position);
    _hints[id] = bank.quotient;
  }

  /// Numbers each point of the function and finds where each value is live.
  void _live() {
    var position = 0;
    for (final block in function.blocks) {
      final reads = _lastRead[block.id] = {};
      final number = block.id.index;
      _start[number] = position++;
      var returned = 0;
      ValueId? tested;
      for (final parameter in block.parameters) {
        _origin[parameter.index] = number;
        if (uses(parameter) > 0) _extend(parameter, _start[number]);
      }
      for (final (i, (id, operation)) in block.definitions.indexed) {
        _origin[id.index] = number;
        if (operation is CallOp) returned = position + 1;
        if (operation is ResultLane && uses(id) != 0) _extend(id, returned);
        if (stops.contains(id)) {
          if (operation.effects.collects) safepoints[id] = const [];
        } else if (operation is CallOp && !tailCalls.contains(id)) {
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
          if (operation is DivideI64 || operation is MultiplyHighI64) {
            _divide(block.definitions, i, position);
          } else if (operation is TryLock32) {
            _exchangeThroughResult(id, position);
          }
          final inputs = switch (operation) {
            SelectI64(:final condition, :final ifTrue, :final ifFalse)
                when condition == tested =>
              [ifTrue, ifFalse],
            _ => operation.inputs,
          };
          tested = operation is SelectI64 && flagsStay
              ? operation.condition
              : null;
          for (final value in inputs.expand(_read)) {
            reads[value] = position;
            _extend(value, position);
          }
          if (uses(id) != 0 && !_comparedInMemory.contains(id)) {
            _extend(id, position + 1);
          }
        }
        position += 2;
      }
      for (final value in _transferReads(block.end)) {
        reads[value] = position;
        _extend(value, position);
      }
      _end[number] = position++;
    }
    _spread();
  }

  Iterable<ValueId> _transferReads(Transfer end) => [
    ...switch (end) {
      Return(:final inputs) => inputs.expand(_read),
      Branch(:final condition) => _read(condition),
      Jump() || Catch() || Stop() || Unreachable() => const <ValueId>[],
    },
    for (final edge in end.edges) ...edge.arguments.expand(_read),
  ];

  /// Propagate ABI preferences to incoming arguments. A back edge can
  /// also give a loop parameter its register, saving a move per iteration.
  void _hint() {
    for (final (i, at) in incoming.indexed) {
      if (at.isRegister) {
        _hints[function.parameters[i]] = at.register;
        _notePassing(function.parameters[i], at.register);
      }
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
              _notePassing(arguments[i], at.register);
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
          final returns = _start[edge.block.index] <= _start[block.id.index];
          if (returns) {
            _nextTrips[argument] = parameter;
          }
          if (back[parameter] case final header?) partners.add(header);
          (_partners[parameter] ??= []).add(argument);
          if (_hints[parameter] case final hint?
              when !_preserve.contains(parameter)) {
            _hints.putIfAbsent(argument, () => hint);
          } else if (returns) {
            if (_preserve.contains(parameter)) back[argument] = parameter;
            if (_hints[argument] case final hint?) _hints[parameter] = hint;
            if (_preserve.contains(argument)) _loopUpdates.add(parameter);
          }
        }
      }
    }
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
    int accesses(ValueId v) => _accesses[v] ?? 0;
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
    final free = _registerFor(value, _poolOf(value), {
      register,
      ..._busy(value, others),
    });
    if (free != null) {
      _take(value, free, others);
    } else {
      locations[value] = slot == null
          ? _memoryFor(value, others)
          : .inSlot(slot);
    }
  }

  List<ValueId> _scanOrder() {
    // A value takes the same place whatever its number, if it is passed.
    final passed = {for (final (i, p) in function.parameters.indexed) p: i};
    int rank(ValueId v) => passed[v] ?? passed.length + v.index;
    return [
      for (var i = 0; i < _first.length; i++)
        if (_first[i] >= 0) ValueId(i),
    ]..sort((a, b) {
      final byStart = _first[a.index] - _first[b.index];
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
    final active = <ValueId>[], inMemory = <ValueId>[];
    for (final value in _scanOrder()) {
      if (locations.containsKey(value)) continue;
      final start = _first[value.index];
      bool ended(ValueId other) => _last[other.index] < start;
      active.removeWhere(ended);
      inMemory.removeWhere(ended);
      final others = active.where((other) => _meet(value, other)).toList();
      // Only a value that needs a slot has to know these.
      final all = others.followedBy(inMemory.where((v) => _meet(value, v)));
      if (slotRoots?.contains(value) == true) {
        locations[value] = .inSlot(_slotFor(value, all));
        inMemory.add(value);
        continue;
      }
      final pool = _poolOf(value), busy = _busy(value, others);
      final fixed = _divided(value);
      var register =
          _interruptions.containsKey(value) && !_preserve.contains(value)
          ? _interruptedRegister(value, pool, busy)
          : _registerFor(value, pool, busy);
      if (register == null) {
        register = _evict(value, pool.where((r) => !fixed.contains(r)), others);
        bool isOut(ValueId other) => !locations[other]!.isRegister;
        inMemory.addAll(active.where(isOut));
        active.removeWhere(isOut);
      }
      if (register == null) {
        locations[value] = _memoryFor(value, all);
        inMemory.add(value);
      } else {
        _take(value, register, all);
        active.add(value);
      }
    }
    saved.sort();
  }

  /// Keeps [value] in [register], which the function saves if its caller
  /// needs it, and gives it a slot if a cold call changes the register.
  void _take(ValueId value, int register, Iterable<ValueId> others) {
    locations[value] = .inRegister(register);
    if (registers.preserves(register)) {
      if (!saved.contains(register)) saved.add(register);
    } else if (_losses(value, register) != 0) {
      _shelves[value] = _slotFor(value, others);
    }
  }
}
