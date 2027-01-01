/// Translates functions in MIR to LIR.
library;

import 'dart:convert';
import 'dart:math' show max, min;
import 'dart:typed_data';

import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_runtime/dartc_runtime.dart';

import 'src/unused.dart';

export 'src/widen.dart' show LaneOrders, LoopDivision, widenLoops;

part 'src/arms.dart';
part 'src/instance.dart';
part 'src/integers.dart';
part 'src/negations.dart';
part 'src/loads.dart';
part 'src/frame_words.dart';
part 'src/fields.dart';
part 'src/count_down.dart';
part 'src/chains.dart';
part 'src/walks.dart';
part 'src/placement.dart';
part 'src/regions.dart';
part 'src/young.dart';
part 'src/barriers.dart';
part 'src/bytes.dart';
part 'src/cells.dart';
part 'src/arrays.dart';
part 'src/arguments.dart';
part 'src/numbers.dart';
part 'src/retained.dart';
part 'src/sinking.dart';
part 'src/spaces.dart';
part 'src/spans.dart';
part 'src/suspension.dart';
part 'src/tag_branches.dart';
part 'src/text.dart';
part 'src/vectors.dart';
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
  /// With [returnsErrors] a command error comes back to its callers, and else
  /// it ends the program. [threadWord] is where the program has its word for
  /// each thread, from the thread pointer on. Without one it asks the system.
  /// Without [heapCalls] the program allocates nothing, and so there is no
  /// collector to tell of anything.
  LirFunction lower({
    String Function(StringData)? literal,
    String Function(Declaration)? symbol,
    Map<BindingWord, int> bindings = const {},
    CallbackThread callbackThread = .darwin,
    int? threadWord,
    bool needsClassTags = true,
    bool everyAllocation = false,
    HeapCalls? heapCalls = noHeapCalls,
    LoweringPlan? inputs,
    CEntry? entry,
    bool returnsErrors = false,
  }) => _Lowering(
    _rememberAhead(
      _nameObjects(_walkBodies(_shareArms(_countDownLoops(this)))),
      heapCalls ?? noHeapCalls,
    ),
    literal,
    symbol,
    bindings,
    callbackThread,
    threadWord,
    needsClassTags,
    everyAllocation,
    heapCalls == null || !everyAllocation && inputs?.frameOnly == true
        ? noHeapCalls
        : heapCalls,
    heapCalls != null,
    inputs,
    entry,
    returnsErrors,
  ).build();
}

/// Calls to collecting functions can reach the collector, and so can every
/// call through a closure in a program that has any.
final class _Lowering(
  final _Ahead _ahead,
  final String Function(StringData)? literal,
  final String Function(Declaration)? symbol,

  final Map<BindingWord, int> bindings,
  final CallbackThread callbackThread,
  final int? threadWord,
  final bool needsClassTags,
  final bool everyAllocation,
  final HeapCalls heapCalls,
  final bool hasHeap,
  final LoweringPlan? inputs,
  final CEntry? entry,
  final bool returnsErrors,
) {
  late final function = _ahead.body;
  late var _next = function.valueLimit;
  late final _frames = everyAllocation ? null : inputs?._destinations;
  late final _result = _frames?[function.declaration] == null ? null : _fresh();
  var _consumed = 0;
  final _records = <ValueId, List<ValueId>>{};
  final _payloads = <ValueId, ValueId>{};
  late final _sources = function.operations;

  late final _sourceBlocks = function.blockTable;
  late final _entries = () {
    final counts = <BlockId, int>{};
    for (final b in function.blocks) {
      for (final edge in b.end.edges) {
        counts[edge.block] = (counts[edge.block] ?? 0) + 1;
      }
    }
    return counts;
  }();

  late final _dominators = function.dominators;
  late final _callsItself = function.blocks.any(
    (b) => b.definitions.any(
      (d) => switch (d.$2) {
        StaticCall(:final target) => target == function.declaration,
        _ => false,
      },
    ),
  );
  late final _zeroTested = _findZeroTested();

  /// Where each object is known to have so many fields.
  late final _accesses = () {
    final accesses = <ValueId, List<_Sized>>{};
    for (final b in function.blocks) {
      for (final (_, op) in b.definitions) {
        if (op case FieldAccess(:final receiver, :final size)) {
          (accesses[receiver] ??= []).add(_Sized(b.id, size));
        }
      }
    }
    return accesses;
  }();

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
  late final _digits = _joinedDigits(function);

  /// The class of each object whose header was read.
  final _tags = <ValueId, _ReadTag>{};

  /// The int that each way into a block brings, taken out of its object.
  final _unboxed = <BlockId, ValueId>{};

  /// How many calls there were behind the last one of a block.
  final _calls = <BlockId, int>{};
  int _callCount = 0;
  late final _addressed = _arraysToAddress(function);
  late final _ownIndices = _findOwnIndices();
  late final _lastFields = _lastReads(function);
  late List<(ValueId, WordOp)> _definitions;
  ValueId? _bindingBase, _heapBase;
  _Entered? _entered;
  ValueId? _resultArea;

  /// The addresses in arrays and spans that this block has computed since the
  /// last call, by array or first byte, then by index and size of an element.
  final _elements = <ValueId, Map<(ValueId, int), ValueId>>{};

  /// For a value, an address so far from it that others are nearer to that, and
  /// how far.
  final _far = <ValueId, (ValueId, int)>{};

  /// Leaves no address in a register across a call or into another block.
  void _forgetPlaces() {
    _elements.clear();
    _far.clear();
  }

  /// A young receiver or one already recorded needs no further barrier
  /// until the next operation that can collect.
  var _covered = <ValueId>{};
  late final _loneStores = _findLoneStores();

  /// The block's last allocation since anything collected: the object, the
  /// receivers covered just before it, and the definitions and result of its
  /// path that collects.
  ({ValueId object, Set<ValueId> before, List<(ValueId, WordOp)> slow})?
  _allocation;

  /// The fields of new objects not yet written, by object. Holes are not
  /// cleared, so each is written zero before anything can read the object
  /// or the collector can trace it.
  final _unwritten = <ValueId, Set<int>>{};

  /// New objects in the frame, whose references are roots already.
  final _inFrame = <ValueId>{};
  late Map<ValueId, _Share> _shares;

  /// A MIR block lowers to blocks in order, which an allocation splits; the
  /// cold block that calls the allocator when the hole is full follows the
  /// block that branches to it.
  final _blocks = <BasicBlock<WordOp>>[];
  late final _wordUses = useCounts(_blocks, _next);

  final _cold =
      <(int, BlockId, List<ValueId>, List<(ValueId, WordOp)>, Transfer)>[];
  late BlockId _segment, _sourceBlock;
  var _coldSource = false;
  late List<ValueId> _segmentParameters;
  late var _nextBlock = function.blockLimit;

  LirFunction build() {
    final signature = entry?.prototype?.registers ?? function.signature;
    function.blocks.forEach(_block);
    for (final (at, id, parameters, definitions, end) in _cold.reversed) {
      _blocks.insert(
        at,
        BasicBlock(id, parameters, definitions, end, cold: true),
      );
    }
    final blocks = withoutUnused(
      _withoutIdleRetains(
        _FrameWords(
          _carryBoth(_choices().toList(), _fresh),
          signature,
          _fresh,
        ).build(),
      ),
      _next,
    );
    final sunk = _Sinking(_withWaysIn(blocks, _label), _next).build();
    final opened = _openSpaces(sunk, _fresh);
    return LirFunction(
      function.declaration,
      _lateSteps(_adjacentAccesses(_testsOfComparisons(opened, _next)), _next),
      signature: signature,
    );
  }

  // New identifiers start beyond the original MIR blocks and values.
  BlockId _label() => BlockId(_nextBlock++);
  ValueId _fresh() => ValueId(_next++);

  ValueId _number(int n) => _add(ConstI64(n));
  ValueId _offset(ValueId base, int n) => _add(AddI64(base, _number(n)));

  /// The numbers that lowering itself has made, and its sums of a value and a
  /// number.
  final _numbers = <ValueId, int>{};
  final _sums = <ValueId, (ValueId, int)>{};

  int? _knownNumber(ValueId v) => switch (_sources[v]) {
    IntLiteral(:final value) => value,
    _ => _numbers[v],
  };

  ValueId _add(WordOp op) {
    if (op is AddI64) {
      if (_added(op) case final known?) return known;
    }
    final id = _fresh();
    switch (op) {
      case ConstI64(:final bits):
        _numbers[id] = bits;
      case AddI64(:final left, :final right):
        if (_knownNumber(right) case final n?) _sums[id] = (left, n);
      default:
        break;
    }
    _definitions.add((id, op));
    return id;
  }

  /// A sum that needs no addition, or adds to a value that comes before.
  ValueId? _added(AddI64 op) {
    final AddI64(:left, :right) = op;
    return switch ((_knownNumber(left), _knownNumber(right))) {
      (final a?, final b?) => _number(a + b),
      (_, 0) => left,
      (0, _) => right,
      (_, final b?) => switch (_sums[left]) {
        (final base, final a) => _offset(base, a + b),
        null => null,
      },
      _ => null,
    };
  }

  ValueId _bindingAddress() => _bindingBase ??= _add(DataAddress(bindingData));

  void _begin(BlockId id, List<ValueId> parameters) {
    _segment = id;
    _segmentParameters = parameters;
    _definitions = [];
  }

  /// What [call], which never returns, needs of the frame. A call with a line is
  /// in a program that records traces, which may show where it stands. A throw
  /// has its trace before it.
  StopFrame _frameAt(StaticCall call) =>
      function.declaration.library == tracedThrows
      ? .left
      : call.target.library == tracedThrows ||
            call.line != null && call.target != throwObject
      ? .kept
      : .any;

  void _block(BasicBlock<MirOp> block) {
    if (_absorbed.contains(block.id)) return;
    _sourceBlock = block.id;
    _coldSource = block.cold;
    final first = block.id == function.blocks.first.id;
    final extra = first ? _result : _unboxed[block.id];
    _begin(block.id, [...block.parameters, ?extra]);
    _bindingBase = null;
    _heapBase = null;
    _forgetPlaces();
    if (entry case final entry? when first) {
      if (entry.prototype case final abi?) _receive(abi);
      _enter(entry);
    }
    _carryCursorInto(block.id);
    for (final parameter in block.parameters) {
      _keepPayload(parameter);
    }
    _covered = _frames == null ? {..._youngIn[block.id]!} : {};
    _allocation = null;
    final regions = everyAllocation
        ? const <int, int>{}
        : _regions[block.id] ?? const <int, int>{};
    _shares = everyAllocation || _frames != null || regions.isNotEmpty
        ? const {}
        : _groups(block);
    final asking = _tagBranch(block, regions);
    if (regions.length > 1) _heapBase = _add(DataAddress(heapState));
    _Mark? mark;
    var until = -1;
    // Without optimization a failure can still lead to other blocks.
    final failure = returnsErrors || block.end is! Return
        ? null
        : failureIn(block);
    for (final (i, (id, op)) in block.definitions.indexed) {
      if (asking != null && i >= asking.at && op is! IntLiteral) continue;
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
        // Those of the object that the call makes come after it.
        if (op is! NewInstance) _definitions.insertAll(before, _clearing());
        _forgetPlaces();
        _calls[_sourceBlock] = ++_callCount;
      }
      if (i == failure) {
        _definitions.length =
            1 + _definitions.lastIndexWhere((d) => d.$1 == id);
        return _end(Stop(id, frame: _frameAt(op as StaticCall)));
      }
      // Only an instance is known to be young after its own allocation.
      if (collects) {
        _covered = _youngAfter(id, op);
        if (_allocation?.object != id) _allocation = null;
      }
      if (i == until) mark = _release(mark!);
    }
    _definitions.addAll(_clearing());
    _ahead.last[block.id]?.forEach(_tell);
    asking == null ? _finishBlock(block.end) : _branchOnTag(asking);
  }

  /// Ends the current block where [source] leaves the one it came from.
  void _finishBlock(Transfer source) {
    final chosen = _chooseField(source);
    var end = switch (chosen) {
      Branch(:final yes, :final no)
          when yes.block == no.block && !_differInLanes(yes, no) =>
        _lowerTransfer(chosen, _add),
      _ => chosen,
    };
    end = _carryCursor(end);
    end = _walk(end);
    if ((_entered, end) case (final entered?, final Return exit)) {
      end = _leave(entered, exit);
      if (entry?.prototype case final abi?) {
        end = _send(abi.result, end as Return);
      }
    }
    if (end is Return && function.signature.returnsLanes) {
      final fields = _fields(end.value);
      end = Return(fields.first, fields.sublist(1));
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
    RecordOp() => _record(op),
    ByteListOp() => _byteOperation(id, op),
    ArrayOp() => _arrayOperation(id, op),
    SpanOp() => _span(op),
    GeneralOp() => _general(id, op),
    TextOp() => _text(id, op),
    ForeignOp() => _foreign(id, op),
    FunctionOp() => _function(id, op),
  };

  late final _bounds = _LoopBounds(function);

  /// The values of sixteen bytes, more than a select can take.
  late final _sixteens = function.lanes;

  /// Whether [yes] and [no], which lead to one block, pass it different lanes.
  bool _differInLanes(Edge yes, Edge no) =>
      _sixteens.isNotEmpty &&
      yes.arguments.indexed.any(
        (v) => v.$2 != no.arguments[v.$1] && _sixteens.contains(v.$2),
      );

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

/// Where an object is known to have so many fields.
final class _Sized(final BlockId block, final int size);
