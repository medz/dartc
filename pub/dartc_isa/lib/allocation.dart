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

part 'src/arms.dart';
part 'src/cold_calls.dart';
part 'src/frame_bounds.dart';
part 'src/frame_split.dart';
part 'src/handlers.dart';
part 'src/held.dart';
part 'src/last_calls.dart';
part 'src/live.dart';
part 'src/loop_order.dart';
part 'src/operands.dart';
part 'src/products.dart';
part 'src/recolor.dart';
part 'src/scan.dart';
part 'src/spills.dart';
part 'src/updates.dart';
part 'src/uses.dart';
part 'src/registers.dart';
part 'src/storage.dart';

/// Where each value of [function] is kept. Constants are made where they are
/// used, and a comparison used only by the next selection or branch is made
/// there, so neither has a place. C keeps the preserved registers where no walk
/// of the stack finds them. So a function whose call of C can come back to the
/// program has all of them in its frame, with the roots that live across that
/// call. With [storesMakeFrames], a store can take the space of a frame. Where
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
  final bool storesMakeFrames = false,
  final bool flagsStay = false,
}) {
  late final registers = switch (function.signature.changes) {
    final count? => _file.first(count),
    null => _file,
  };
  late final blockParameters = () {
    final parameters = BlockTable<List<ValueId>>(function.blockLimit);
    for (final block in function.blocks) {
      parameters[block.id] = block.parameters;
    }
    return parameters;
  }();
  late final _dominators = function.dominators;

  /// The calls in each block that can collect.
  late final _collections = {
    for (final b in function.blocks)
      if (b.definitions.any(_collects))
        b.id: [for (final (id, _) in b.definitions.where(_collects)) id],
  };
  late final constants = ValueTable<int>(function.valueLimit);
  late final comparisons = ValueTable<Comparison>(function.valueLimit);

  /// Words that the test at the end of a block compares where they are.
  late final _comparedInMemory = ValueSet(function.valueLimit);
  late final Map<ValueId, int> displacements;

  /// The register with the address of the isolate, if the program has any.
  final int? _isolateBase = isolated.isEmpty ? null : isolate;
  late var _locations = ValueTable<Location>(function.valueLimit);
  ValueTable<Location> get locations => _locations;

  /// The values in each register.
  late final _holders = () {
    final holders = <int, List<ValueId>>{};
    for (final value in locations.keys) {
      final at = locations[value]!;
      if (at.isRegister && _first[value.index] >= 0) {
        (holders[at.register] ??= []).add(value);
      }
    }
    return holders;
  }();
  late final _coldBlocks = {
    for (final b in function.blocks)
      if (b.cold) b.id,
  };
  late final doubles = ValueSet(function.valueLimit)
    ..addAll(function.signature.doubles.map((i) => function.parameters[i]));

  /// The values of sixteen bytes, whose place without a register is two slots.
  late final wide = lanesOf(function);

  /// What a throw through this frame restores: the saved registers, which
  /// lie [distance] bytes below the frame record.
  FrameExit frameExit({required int distance}) {
    var bits = 0;
    for (final (i, r) in registers.bank.indexed) {
      if (saved.contains(r)) bits |= 1 << i;
    }
    return (bits, distance);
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
  late final references = ValueSet(function.valueLimit);

  /// References live across a collecting call, in slots and preserved words.
  final safepoints = <ValueId, List<Location>>{};

  /// Where the storage of the frame holds references at each of those calls.
  final traced = <ValueId, Set<int>>{};

  /// Whether C can call the program while a call here waits for it.
  var _comesBack = false;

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
      _links ||
      _addressesFrame ||
      // Forming an address beyond this takes the link register on ARM64.
      incoming.length > 4096 ||
      saved.isNotEmpty ||
      slots != 0 ||
      bufferBytes != 0;

  late final _uses = Int32List(function.valueLimit);
  late var _nextBlock = function.blockLimit;

  /// By number, the first and last point of each block, the block of each
  /// value, and the first and last point where the value is needed, or -1.
  late final _start = Int32List(function.blockLimit);
  late final _end = Int32List(function.blockLimit);
  late final _origin = Int32List(function.valueLimit);
  late final _first = _points(), _last = _points();
  final _calls = <ValueId>{};
  var _links = false;
  late final _preserve = ValueSet(function.valueLimit);

  /// The values that each call in a cold block interrupts, the calls that
  /// interrupt each value and the slot for a value that they change.
  final _interrupted = <ValueId, ({CallOp call, List<ValueId> live})>{};
  final _interruptions = <ValueId, List<CallOp>>{};

  /// The calls among these that are not in a cold block, if there are any.
  Map<ValueId, List<CallOp>>? _warmCalls;
  final _shelves = <ValueId, int>{};
  final _inSlots = <_InSlot>[];

  /// How often each value comes in a register or is passed in it.
  final _passings = <(ValueId, int), int>{};
  late final _accesses = _countAccesses();
  late final _saving = _countSaving();
  late final _reads = BlockTable<_Reads>(function.blockLimit);
  late final _lastReads = _LastReads(this);

  /// By number, where the list at hand has each value, if it does.
  late final _at = Int32List(function.valueLimit);
  late final _hints = ValueTable<int>(function.valueLimit);

  /// The words that arithmetic can read where they are, each with the operand
  /// that this then overwrites.
  final _inMemory = <ValueId, ValueId>{};

  /// The operand whose register a result should not take, as it is read after
  /// that is written.
  final _avoided = <ValueId, ValueId>{};
  final _divides = <int>[];

  /// The values passed to or from each value along edges.
  late final _partners = ValueTable<List<ValueId>>(function.valueLimit);
  late final _loopUpdates = ValueSet(function.valueLimit);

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
    final inFrame = _comesBack ? <ValueId>{} : null;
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

  /// Saves the preserved registers with these [places] in their order, or all.
  void _save(Set<int>? places) {
    final bank = registers.preserved;
    for (final r in places == null ? bank : places.map((i) => bank[i])) {
      if (!saved.contains(r)) saved.add(r);
    }
  }

  /// The same backwards walk identifies words to preserve at every call
  /// and reference roots at collecting calls. An interval can span an
  /// unrelated branch in which the value is never live.
  Map<ValueId, List<ValueId>> _liveAtCalls(Set<ValueId>? inFrame) {
    final roots = <ValueId, List<ValueId>>{};
    if (!calls) return roots;
    final live = _LiveValues(_at);
    for (final block in function.blocks) {
      live.clear();
      for (final edge in block.end.edges) {
        _forEachLiveIn(edge.block, live.add);
      }
      _readAtEnd(block.end, live.add);
      for (final (id, operation) in block.definitions.reversed) {
        live.remove(id);
        if (operation is CallOp && _calls.contains(id)) {
          _interrupt(block, id, operation, live.values);
          if (operation.effects.collects) {
            final at = live.values.where(references.contains).toList();
            roots[id] = at;
            if (_leadsBack(operation)) inFrame!.addAll(at);
          }
        }
        if (needed(id, operation)) {
          for (final input in operation.inputs) {
            _forEachRead(input, live.add);
          }
        }
      }
    }
    return roots;
  }

  /// Whether [call] is one of C during which C can call the program.
  static bool _leadsBack(WordOp call) =>
      call is CallAddress && call.through != null && call.effects.collects;

  /// How often [value] is used.
  int uses(ValueId value) =>
      value.index < _uses.length ? _uses[value.index] : 0;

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

  /// Calls [each] with the values that using [value] reads from places.
  void _forEachRead(ValueId value, void Function(ValueId) each) {
    if (constants.containsKey(value) || _comparedInMemory.contains(value)) {
      return;
    }
    if (comparisons[value] case Comparison(:final left, :final right)) {
      _forEachRead(left, each);
      _forEachRead(right, each);
    } else {
      each(value);
    }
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
      final reads = _reads[block.id] = _Reads();
      void read(ValueId value) {
        reads.note(value, position, _at);
        _extend(value, position);
      }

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
        if (operation is CallOp && stops.contains(id)) {
          if (operation.effects.collects) safepoints[id] = const [];
        } else if (operation is CallOp && !tailCalls.contains(id)) {
          _calls.add(id);
          _links = _links || registers.links(operation);
          if (_leadsBack(operation)) {
            _comesBack = true;
            _save(null);
          }
          if (operation case CallDirect(collects: true, :final capture)) {
            _save(capture);
          }
        }
        if (needed(id, operation)) {
          if (operation is DivideI64 ||
              operation is MulI64 ||
              operation is MultiplyHighI64) {
            _divide(block.definitions, i, position);
          } else if (operation is TryLock32) {
            _exchangeThroughResult(id, position);
          }
          final inputs = switch (operation) {
            SelectI64(:final condition, :final ifTrue, :final ifFalse)
                when condition == tested =>
              [ifTrue, ifFalse],
            MultiplyHighI64()
                when registers.division != null &&
                    highHalf(block.definitions, i - 1) != null =>
              const <ValueId>[],
            _ => operation.inputs,
          };
          tested = operation is SelectI64 && flagsStay
              ? operation.condition
              : null;
          for (final input in inputs) {
            _forEachRead(input, read);
          }
          if (uses(id) != 0 && !_comparedInMemory.contains(id)) {
            _extend(id, position + 1);
          }
        }
        position += 2;
      }
      _readAtEnd(block.end, read);
      _end[number] = position++;
    }
    _spread();
  }

  /// Calls [each] with the values that [end] reads from places.
  void _readAtEnd(Transfer end, void Function(ValueId) each) {
    switch (end) {
      case Return(:final inputs):
        for (final input in inputs) {
          _forEachRead(input, each);
        }
      case Branch(:final condition):
        _forEachRead(condition, each);
      case Jump() || Catch() || Stop() || Unreachable():
        break;
    }
    for (final edge in end.edges) {
      for (final argument in edge.arguments) {
        _forEachRead(argument, each);
      }
    }
  }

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
        if (registers.readLate(operation) case final value?) {
          _avoided[id] = value;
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
              _hints[arguments[i]] ??= at.register;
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
            _hints[argument] ??= hint;
          } else if (returns) {
            if (_preserve.contains(parameter)) back[argument] = parameter;
            if (_hints[argument] case final hint?) _hints[parameter] = hint;
            if (_preserve.contains(argument)) _loopUpdates.add(parameter);
          }
        }
      }
    }
  }
}
