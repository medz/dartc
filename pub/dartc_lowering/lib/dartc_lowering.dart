import 'dart:convert';
import 'dart:math' show max, min;

import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_runtime/dartc_runtime.dart';

part 'src/areas.dart';
part 'src/arms.dart';
part 'src/instance.dart';
part 'src/integers.dart';
part 'src/layers.dart';
part 'src/negations.dart';
part 'src/loads.dart';
part 'src/fields.dart';
part 'src/count_down.dart';
part 'src/layer_sums.dart';
part 'src/chains.dart';
part 'src/regions.dart';
part 'src/young.dart';
part 'src/bytes.dart';
part 'src/cells.dart';
part 'src/arrays.dart';
part 'src/bits.dart';
part 'src/arguments.dart';
part 'src/text.dart';
part 'src/general.dart';
part 'src/choices.dart';
part 'src/entries.dart';
part 'src/foreign.dart';

/// Calls that may collect and calls that cannot publish their allocations.
typedef HeapCalls = ({
  Set<Declaration> collecting,
  Set<Declaration> retainingNothing,
});

extension on HeapCalls {
  /// Whether [op] can run the collector in this program.
  bool mayCollect(MirOp op) => switch (op) {
    StaticCall(:final target) => collecting.contains(target),
    Invoke() => collecting.isNotEmpty,
    _ => op.effects.collects,
  };
}

const HeapCalls noHeapCalls = (collecting: {}, retainingNothing: {});

extension MirLowering on MirFunction {
  /// This function in 64-bit machine words. A branch whose edges reach the
  /// same block selects each argument that differs, since both are computed.
  LirFunction lower({
    String Function(StringData)? literal,
    String Function(Declaration)? symbol,
    Map<BindingWord, int> bindings = const {},
    CallbackThread callbackThread = .darwin,
    bool needsClassTags = true,
    bool argumentVector = false,
    bool everyAllocation = false,
    HeapCalls heapCalls = noHeapCalls,
    LoweringPlan? inputs,
    CEntry? entry,
  }) => _Lowering(
    _shareArms(_countDownLoops(this)),
    literal,
    symbol,
    bindings,
    callbackThread,
    needsClassTags,
    argumentVector,
    everyAllocation,
    !everyAllocation && inputs?.frameOnly == true ? noHeapCalls : heapCalls,
    inputs,
    entry,
  ).build();
}

/// Calls to collecting functions can reach the collector, and so can every
/// call through a closure in a program that has any.
final class _Lowering(
  final MirFunction function,
  final String Function(StringData)? literal,
  final String Function(Declaration)? symbol,
  final Map<BindingWord, int> bindings,
  final CallbackThread callbackThread,
  final bool needsClassTags,
  final bool argumentVector,
  final bool everyAllocation,
  final HeapCalls heapCalls,
  final LoweringPlan? inputs,
  final CEntry? entry,
) {
  late final _area = _grants?.owners[function.declaration];
  late final _grants = everyAllocation ? null : inputs?._grants;
  late final ValueId _temporary;
  late var _next = function.valueLimit;
  late final _frames = everyAllocation ? null : inputs?._destinations;
  late final _result =
      function.signature.recordResult != 0 ||
          _frames?[function.declaration] != null
      ? _fresh()
      : null;
  var _consumed = 0;
  final _records = <ValueId, List<ValueId>>{};
  final _payloads = <ValueId, ValueId>{};
  late final _borrowed = function.borrowedArguments.toSet();
  late final _sources = function.indexDefinitions();

  late final _sourceBlocks = function.indexBlocks();
  late final _entries = () {
    final counts = <BlockId, int>{};
    for (final b in function.blocks) {
      for (final edge in b.end.edges) {
        counts[edge.block] = (counts[edge.block] ?? 0) + 1;
      }
    }
    return counts;
  }();

  late final _dominators = Dominators(function.blocks);

  /// Arms whose work their branch already does.
  final _absorbed = <BlockId>{};

  late final _regions = function.regions(heapCalls);
  late final _youngIn = _youngAtEntry();
  late final _bumps = everyAllocation || _frames != null
      ? const <BlockId, _LoopCursor>{}
      : _loopCursors();
  late final _exits = {
    for (final loop in _bumps.values.toSet())
      for (final exit in loop.exits) exit: loop,
  };
  late final _strings = _stringParts(function);

  /// The first read of a String's header serves every block it dominates.
  final _stringViews =
      <ValueId, ({BlockId block, ValueId wide, ValueId? payload})>{};
  late final _indexedStrings = {
    for (final op in _sources.values.whereType<StringUnit>()) op.value,
  };
  late final _addressed = _arraysToAddress(function);
  late final _packed = _bitArrays(function);
  late final _lastFields = _lastReads(function);
  late List<(ValueId, WordOp)> _definitions;
  ValueId? _bindingBase, _heapBase;
  _Entered? _entered;
  ValueId? _resultArea;
  late final _lanes = <ValueId, List<ValueId>>{};

  /// A young receiver or one already recorded needs no further barrier
  /// until the next operation that can collect.
  var _covered = <ValueId>{};

  /// The block's last allocation since anything collected: the object, the
  /// receivers covered just before it, and the definitions and result of its
  /// path that collects.
  ({ValueId object, Set<ValueId> before, List<(ValueId, WordOp)> slow})?
  _allocation;

  /// The fields of new objects not yet written, by object. Holes are not
  /// cleared, so each is written zero before anything can read the object
  /// or the collector can trace it.
  final _unwritten = <ValueId, Set<int>>{};
  late Map<ValueId, _Share> _shares;

  /// A MIR block lowers to blocks in order, which an allocation splits; the
  /// cold block that calls the allocator when the hole is full follows the
  /// block that branches to it.
  final _blocks = <BasicBlock<WordOp>>[];
  late final _wordUses = () {
    final counts = <ValueId, int>{};
    void use(ValueId v) => counts[v] = (counts[v] ?? 0) + 1;
    for (final block in _blocks) {
      for (final (_, op) in block.definitions) {
        op.inputs.forEach(use);
      }
      block.end.inputs.forEach(use);
    }
    return counts;
  }();

  final _cold =
      <(int, BlockId, List<ValueId>, List<(ValueId, WordOp)>, Transfer)>[];
  late BlockId _segment, _sourceBlock;
  var _coldSource = false;
  late List<ValueId> _segmentParameters;
  late var _nextBlock = function.blockLimit;

  LirFunction build() {
    if (_grants?.builders[function.declaration] case final plan?) {
      _layers(plan);
    } else if (_grants?.sums[function.declaration] case final sum?) {
      _layerSum(sum);
    } else {
      function.blocks.forEach(_block);
    }
    for (final (at, id, parameters, definitions, end) in _cold.reversed) {
      _blocks.insert(
        at,
        BasicBlock(id, parameters, definitions, end, cold: true),
      );
    }
    return LirFunction(
      function.declaration,
      _adjacentLoads(_branchesOnComparisons(_carriedChoices())),
      signature: entry?.prototype?.registers ?? function.signature,
    );
  }

  // New identifiers start beyond the original MIR blocks and values.
  BlockId _label() => BlockId(_nextBlock++);
  ValueId _fresh() => ValueId(_next++);

  ValueId _number(int n) => _add(ConstI64(n));
  ValueId _offset(ValueId base, int n) => _add(AddI64(base, _number(n)));

  ValueId _add(WordOp op) {
    final id = _fresh();
    _definitions.add((id, op));
    return id;
  }

  ValueId _bindingAddress() => _bindingBase ??= _add(DataAddress(bindingData));

  // A complete replacement keeps no MIR labels or values.
  List<ValueId> _entry(int count) {
    _next = _nextBlock = 0;
    _begin(_label(), [for (var i = 0; i < count; i++) _fresh()]);
    return _segmentParameters;
  }

  void _begin(BlockId id, List<ValueId> parameters) {
    _segment = id;
    _segmentParameters = parameters;
    _definitions = [];
  }

  void _block(BasicBlock<MirOp> block) {
    if (_absorbed.contains(block.id)) return;
    _sourceBlock = block.id;
    _coldSource = block.cold;
    _begin(
      block.id,
      _result != null && block.id == function.blocks.first.id
          ? [...block.parameters, _result]
          : block.parameters,
    );
    _bindingBase = null;
    _heapBase = null;
    if (entry case final entry? when block.id == function.blocks.first.id) {
      if (entry.prototype case final abi?) _receive(abi);
      _enter(entry);
    }
    _carryCursorInto(block.id);
    block.parameters.forEach(_keepPayload);
    _covered = _frames == null ? {..._youngIn[block.id]!} : {};
    _allocation = null;
    final regions = everyAllocation || _area != null
        ? const <int, int>{}
        : _regions[block.id] ?? const <int, int>{};
    _shares = everyAllocation || _frames != null || regions.isNotEmpty
        ? const {}
        : _groups(block);
    if (regions.length > 1) _heapBase = _add(DataAddress(heapState));
    _Mark? mark;
    var until = -1;
    for (final (i, (id, op)) in block.definitions.indexed) {
      if (regions[i] case final last?) {
        mark ??= _mark();
        until = last;
      } else if (i > until && mark != null && heapCalls.mayCollect(op)) {
        mark = null;
      }
      final writing = op is WriteField && !_unwritten.containsKey(op.value);
      final reads = writing ? [op.value] : op.inputs;
      // A later part of a shared grant cannot collect.
      final collects =
          heapCalls.mayCollect(op) && (_shares[id]?.offset ?? 0) == 0;
      if (op is NewInstance ||
          collects && !op.effects.calls ||
          reads.any(_unwritten.containsKey)) {
        _definitions.addAll(_clearing());
      }
      final before = _definitions.length;
      final word = _operation(id, op);
      if (word != null) _definitions.add((id, word));
      _keepPayload(id);
      if (writing) _unwritten[op.receiver]?.remove(op.field);
      if (_definitions.skip(before).any((d) => d.$2 is CallOp)) {
        _definitions.insertAll(before, _clearing());
      }
      // Only an instance is known to be young after its own allocation.
      if (collects) {
        _covered = {if (op is InstanceOp) id};
        if (_allocation?.object != id) _allocation = null;
      }
      if (i == until) mark = _release(mark!);
    }
    _definitions.addAll(_clearing());
    _finishBlock(block.end);
  }

  /// Ends the current block where [source] leaves the one it came from.
  void _finishBlock(Transfer source) {
    var end = _lowerTransfer(_chooseField(source), _add);
    end = _carryCursor(end);
    end = _walk(end);
    if ((_entered, end) case (final entered?, final Return exit)) {
      end = _leave(entered, exit);
      if (entry?.prototype case final abi?) {
        end = _send(abi.result, end as Return);
      }
    }
    if (_result case final result?
        when end is Return && function.signature.recordResult != 0) {
      final value = end.value, fields = _records[value];
      _writeFields(
        result,
        function.signature.recordResult,
        (i) => fields?[i] ?? _add(LoadWord(value, .word, 8 * i)),
      );
      end = Return(result);
    }
    _end(end);
  }

  /// Ends the current block with [end] and starts [next].
  void _split(
    Transfer end,
    BlockId next,
    List<ValueId> parameters, {
    bool cold = false,
  }) {
    _end(end, cold: cold);
    _begin(next, parameters);
  }

  void _end(Transfer end, {bool cold = false}) {
    _blocks.add(
      BasicBlock(
        _segment,
        _segmentParameters,
        _definitions,
        end,
        cold: cold || _coldSource,
      ),
    );
  }

  WordOp? _operation(ValueId id, MirOp op) => switch (op) {
    ScalarOp() => _scalar(op),
    InstanceOp() => _instance(id, op),
    CellOp() => _cell(op),
    RecordOp() => _record(id, op),
    ByteListOp() => _byteOperation(id, op),
    ArrayOp() => _arrayOperation(id, op),
    GeneralOp() => _general(id, op),
    TextOp() => _text(id, op),
    ForeignOp() => _foreign(id, op),
    FunctionOp() => _function(id, op),
  };

  late final _bounds = _LoopBounds(function);

  WordOp _space(int bytes) {
    if (_frames == null || _result == null) return StackSpace(bytes);
    final offset = _consumed;
    _consumed += bytes;
    return ObjectAddress(_result, _number(offset));
  }
}

Transfer _lowerTransfer(Transfer end, ValueId Function(WordOp) add) {
  if (end case Branch(:final condition, :final yes, :final no)
      when yes.block == no.block) {
    final arguments = <ValueId>[];
    for (final (i, ifTrue) in yes.arguments.indexed) {
      final ifFalse = no.arguments[i];
      arguments.add(
        ifTrue == ifFalse ? ifTrue : add(SelectI64(condition, ifTrue, ifFalse)),
      );
    }
    return Jump(Edge(yes.block, arguments));
  }
  return end;
}

/// A returned, stored or externally passed value may outlive its frame.
/// Follow its sources across calls and branches. Each value enters the
/// queue at most once, even when several functions call one another.
Map<Declaration, MirFunction> placeInstances(
  Map<Declaration, MirFunction> bodies,
) {
  final candidates = {
    for (final f in bodies.values)
      if (_needsPlacement(f)) f.declaration,
  };
  if (candidates.isEmpty) return bodies;

  final escaping = <_Input>{}, pending = <_Input>[];
  void add(_Input value) {
    if (escaping.add(value)) pending.add(value);
  }

  final incoming = _argumentSources(bodies, (from, _, op) {
    switch (op) {
      case WriteField(:final value) ||
          WriteElement(:final value) ||
          WriteCell(:final value) ||
          WriteBinding(:final value):
        add((from, value));
      case StaticCall(:final arguments) ||
          Invoke(:final arguments) ||
          ConstructRecord(fields: final arguments):
        for (final v in arguments) {
          add((from, v));
        }
      default:
        break;
    }
  });
  for (final f in bodies.values) {
    for (final block in f.blocks) {
      if (block.end case Return(:final value)) add((f.declaration, value));
      // A value live into the next iteration may alias a fresh allocation
      // made by the very same instruction. A single frame slot cannot hold both.
      for (final edge in block.end.edges) {
        if (edge.block.index <= block.id.index) {
          for (final v in edge.arguments) {
            add((f.declaration, v));
          }
        }
      }
    }
  }
  while (pending.isNotEmpty) {
    incoming[pending.removeLast()]?.forEach(add);
  }
  return {
    ...bodies,
    for (final id in candidates) id: _placed(bodies[id]!, escaping),
  };
}

bool _needsPlacement(MirFunction body) {
  for (final b in body.blocks) {
    for (final (_, op) in b.definitions) {
      if (op case NewInstance(storage: .unlessEscaping)) return true;
    }
  }
  return false;
}

MirFunction _placed(MirFunction body, Set<_Input> escaping) {
  MirOp place(ValueId id, MirOp op) {
    if (op case NewInstance(
      :final classTag,
      :final fields,
      storage: .unlessEscaping,
    )) {
      final storage = escaping.contains((body.declaration, id))
          ? InstanceStorage.heap
          : InstanceStorage.frame;
      return NewInstance(classTag, fields, storage: storage);
    }
    return op;
  }

  return body.withBlocks([
    for (final block in body.blocks)
      BasicBlock(block.id, block.parameters, [
        for (final (id, op) in block.definitions) (id, place(id, op)),
      ], block.end),
  ]);
}
