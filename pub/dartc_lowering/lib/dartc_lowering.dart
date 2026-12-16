import 'dart:convert';

import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_runtime/dartc_runtime.dart';

part 'src/areas.dart';
part 'src/layers.dart';
part 'src/layer_sums.dart';
part 'src/chains.dart';
part 'src/regions.dart';
part 'src/young.dart';
part 'src/bytes.dart';
part 'src/bits.dart';
part 'src/arguments.dart';
part 'src/text.dart';

/// Calls that may collect and calls that cannot publish their allocations.
typedef HeapCalls = ({
  Set<Declaration> collecting,
  Set<Declaration> retainingNothing,
});

const HeapCalls noHeapCalls = (collecting: {}, retainingNothing: {});

extension MirLowering on MirFunction {
  /// This function in 64-bit machine words. A branch whose edges reach the
  /// same block selects each argument that differs, since both are computed.
  LirFunction lower({
    String Function(String)? literal,
    String Function(Declaration)? symbol,
    Map<BindingWord, int> bindings = const {},
    bool needsClassTags = true,
    bool argumentVector = false,
    bool everyAllocation = false,
    HeapCalls heapCalls = noHeapCalls,
    CallInputs? inputs,
  }) => _Lowering(
    this,
    literal,
    symbol,
    bindings,
    needsClassTags,
    argumentVector,
    everyAllocation,
    !everyAllocation && inputs?.frameOnly == true ? noHeapCalls : heapCalls,
    inputs,
  ).build();
}

/// Calls to collecting functions can reach the collector, and so can every
/// call through a closure in a program that has any.
final class _Lowering(
  final MirFunction function,
  final String Function(String)? literal,
  final String Function(Declaration)? symbol,
  final Map<BindingWord, int> bindings,
  final bool needsClassTags,
  final bool argumentVector,
  final bool everyAllocation,
  final HeapCalls heapCalls,
  final CallInputs? inputs,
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

  late final _regions = function.regions(heapCalls);
  late final _youngIn = _youngAtEntry();
  late final _packed = _bitArrays(function);
  late final _lastFields = _lastReads(function);
  late List<(ValueId, WordOp)> _definitions;
  ValueId? _bindingBase, _heapBase;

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
  final _cold = <(int, BlockId, List<(ValueId, WordOp)>, Transfer)>[];
  late BlockId _segment;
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
    for (final (at, id, definitions, end) in _cold.reversed) {
      _blocks.insert(
        at,
        BasicBlock(id, const [], definitions, end, cold: true),
      );
    }
    return LirFunction(
      function.declaration,
      _blocks,
      signature: function.signature,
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
    _begin(
      block.id,
      _result != null && block.id == function.blocks.first.id
          ? [...block.parameters, _result]
          : block.parameters,
    );
    _bindingBase = null;
    _heapBase = null;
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
      } else if (i > until && mark != null && _movesCursor(op, heapCalls)) {
        mark = null;
      }
      final writing = op is WriteField && !_unwritten.containsKey(op.value);
      final reads = writing ? [op.value] : mirInputs(op);
      if (op is NewInstance ||
          op is NewChain ||
          reads.any(_unwritten.containsKey)) {
        _definitions.addAll(_clearing());
      }
      final before = _definitions.length;
      final word = _operation(id, op);
      if (word != null) _definitions.add((id, word));
      if (op is NewByteList) _payloads[id] = _payload(id);
      if (writing) _unwritten[op.receiver]?.remove(op.field);
      if (_definitions
          .skip(before)
          .any((d) => d.$2 is CallDirect || d.$2 is CallAddress)) {
        _definitions.insertAll(before, _clearing());
      }
      if (word case CallDirect(collects: true) || CallAddress(collects: true)) {
        _covered = {};
        _allocation = null;
      }
      if (i == until) mark = _release(mark!);
    }
    _definitions.addAll(_clearing());
    var end = _lowerTransfer(block.end, _add);
    if (end is Jump) end = _walk(end);
    if (_result case final result?
        when end is Return && function.signature.recordResult != 0) {
      final source = end.value, fields = _records[source];
      _writeFields(
        result,
        function.signature.recordResult,
        (i) => fields?[i] ?? _add(LoadWord(source, .word, 8 * i)),
      );
      end = Return(result);
    }
    _end(end);
  }

  /// Writes zero to every field of a new object not yet written.
  List<(ValueId, WordOp)> _clearing() {
    if (_unwritten.values.every((fields) => fields.isEmpty)) {
      _unwritten.clear();
      return const [];
    }
    final zero = _fresh();
    final stores = [
      (zero, ConstI64(0)),
      for (final MapEntry(key: object, value: fields) in _unwritten.entries)
        for (final field in fields)
          (_fresh(), InitializeWord(object, zero, heapFormat.offsetOf(field))),
    ];
    _unwritten.clear();
    return stores;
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
      BasicBlock(_segment, _segmentParameters, _definitions, end, cold: cold),
    );
  }

  Null _allocate(ValueId id, int tag, int fields) {
    final share = _shares[id];
    if (share == null) {
      _reserve(id, tag, _number(heapFormat.allocationSize(fields)));
    } else if (share.offset == 0) {
      _reserve(id, tag, _number(share.bytes));
      _allocation = null;
    } else {
      _definitions.add((id, ObjectAddress(share.first, _number(share.offset))));
      _add(StoreWord(id, _number(tag), .word));
      _covered.add(id);
    }
  }

  /// Both the bump and the refill paths yield the first byte of a grant.
  /// The batch loop writes a tag at the start of every object itself.
  ValueId _reserve(ValueId id, int tag, ValueId bytes, {bool batch = false}) {
    final heap = _heapBase ??= _add(DataAddress(heapState));
    final cursor = _add(LoadWord(heap, .word, youngCursor));
    final after = _add(AddI64(cursor, bytes));
    final limit = _add(LoadWord(heap, .word, youngLimit));
    final full = _add(SignedLessI64(limit, after));
    final fast = _label(), slow = _label();
    final join = _label();
    _split(Branch(full, Edge(slow), Edge(fast)), fast, const []);
    _add(StoreWord(heap, after, .word, youngCursor));
    if (!batch) _add(StoreWord(cursor, _number(tag), .word));
    _split(Jump(Edge(join, [cursor])), join, [id]);
    final tagged = _fresh(), made = _fresh();
    final collecting = <(ValueId, WordOp)>[
      (tagged, ConstI64(tag)),
      (
        made,
        CallDirect(
          allocateObject,
          [tagged, bytes],
          signature: const CallSignature(returnsReference: true),
          collects: true,
        ),
      ),
    ];
    _cold.add((_blocks.length, slow, collecting, Jump(Edge(join, [made]))));
    _allocation = (object: id, before: _covered, slow: collecting);
    _covered = {id};
    return id;
  }

  /// Select the base before the load. Either unchosen field can be
  /// outside this object, even if its offset is valid in another class.
  WordOp _taggedLoad(ReadTaggedField field) {
    final ReadTaggedField(:receiver, :boundary, :below, :otherwise) = field;
    final tag = _add(LoadWord(receiver, heapFormat.tagWidth));
    final offset = heapFormat.offsetOf(otherwise);
    final delta = heapFormat.offsetOf(below) - offset;
    // With two possible tags the two valid offsets may lie on a single
    // word-stride line. A shifted subtraction then needs no comparison.
    if (field.pair case (final lo, final hi)
        when lo < boundary && hi >= boundary && delta % (hi - lo) == 0) {
      final step = delta ~/ (hi - lo);
      final displacement = offset + hi * step;
      if (displacement >= 0 && displacement < 32768) {
        final address = _add(SubProductI64(receiver, tag, _number(step)));
        return LoadWord(address, .word, displacement);
      }
    }
    final alternate = _offset(receiver, delta);
    final test = _add(SignedLessI64(tag, _number(boundary)));
    final base = _add(SelectI64(test, alternate, receiver));
    return LoadWord(base, .word, offset);
  }

  void _writeFields(ValueId area, int width, ValueId Function(int) field) {
    for (var i = 0; i < width; i++) {
      _add(StoreWord(area, field(i), .word, 8 * i));
    }
  }

  Null _construct(ValueId id, List<ValueId> fields) {
    _records[id] = fields;
    if (_borrowed.contains(id)) {
      _definitions.add((id, StackSpace(8 * fields.length)));
      _writeFields(id, fields.length, fields.elementAt);
    }
    return null;
  }

  WordOp _binary(BinaryWord op, ValueId left, ValueId right) => switch (op) {
    IntAdd() => AddI64(left, right),
    IntSubtract() => SubI64(left, right),
    IntMultiply() => MulI64(left, right),
    IntAnd() => AndI64(left, right),
    IntShiftLeft() => SelectI64(
      _add(SignedLessI64(right, _number(64))),
      _add(ShiftLeftI64(left, right)),
      _number(0),
    ),
    WordEquals() => EqualI64(left, right),
    IntLess() => SignedLessI64(left, right),
  };

  WordOp? _operation(ValueId id, MirOp operation) => switch (operation) {
    KeepAlive(:final value) => RetainReference(value),
    NewChain() => _chain(id, operation),
    NewInstance(:final classTag, :final fields, :final storage) => _newInstance(
      id,
      classTag,
      fields,
      storage,
    ),
    NewCells(:final count) => StackSpace(8 * (count == 0 ? 1 : count)),
    ReadCell(:final area, :final slot) => LoadWord(area, .word, 8 * slot),
    WriteCell(:final area, :final slot, :final value) => StoreWord(
      area,
      value,
      .word,
      8 * slot,
    ),
    ClassTag(:final receiver) => LoadWord(receiver, heapFormat.tagWidth),
    ReadTaggedField() => _taggedLoad(operation),
    ReadField(:final receiver, :final field, reference: true) => LoadReference(
      receiver,
      heapFormat.offsetOf(field),
    ),
    ReadField(:final receiver, :final field) => LoadWord(
      receiver,
      .word,
      heapFormat.offsetOf(field),
    ),
    WriteField(:final receiver, :final field, :final value, :final reference) =>
      _writeField(id, receiver, field, value, reference: reference),
    IntLiteral(:final value) => ConstI64(value),
    IntToDouble(:final value) => SignedI64ToF64(value),
    DoubleSqrt(:final value) => SqrtF64(value),
    StringLiteral(:final text) => DataAddress(literal!(text)),
    final IntegerText text => _integerText(text),
    IntToString(:final value) => CallDirect(decimalText, [
      value,
      _add(StackSpace(decimalBufferBytes)),
    ]),
    IsNull(:final value) => EqualI64(value, _number(0)),
    FunctionReference(:final target) => DataAddress(symbol!(target)),
    Invoke(:final function, :final arguments) => CallAddress(
      function,
      arguments,
      collects: heapCalls.collecting.isNotEmpty,
    ),
    NullLiteral() => ConstI64(0),
    BinaryWord(:final left, :final right) => _binary(operation, left, right),
    ReadBinding(:final word) => LoadWord(
      _bindingAddress(),
      .word,
      bindings[word]!,
    ),
    WriteBinding(:final word, :final value) => StoreWord(
      _bindingAddress(),
      value,
      .word,
      bindings[word]!,
    ),
    ProjectRecord(:final record, :final index) => switch (_records[record]) {
      final fields? => CopyI64(fields[index]),
      null => LoadWord(record, .word, index * 8),
    },
    ByteListOp() => _byteOperation(id, operation),
    ListLength(:final list) =>
      argumentVector ? LoadWord(list, .word) : CopyI64(list),
    ArgumentAt(:final list, :final index) => _argument(list, index),
    StaticCall() => _call(id, operation),
    ConstructRecord(:final fields) => _construct(id, fields),
  };

  late final _bounds = _LoopBounds(function);

  WordOp _argument(ValueId list, ValueId index) {
    final data = _add(LoadWord(list, .word, 8));
    if (_bounds.literal(index) case final i? when i < 4096) {
      return LoadWord(data, .word, i * 8);
    }
    return LoadWord(_add(SubProductI64(data, index, _number(-8))), .word);
  }

  WordOp _space(int bytes) {
    if (_frames == null || _result == null) return StackSpace(bytes);
    final offset = _consumed;
    _consumed += bytes;
    return ObjectAddress(_result, _number(offset));
  }

  CallDirect _call(ValueId id, StaticCall call) {
    if (_area case final area? when area.target == call.target) {
      return _constructIn(id, call, area);
    }
    final bytes = _frames?[call.target] ?? 8 * call.signature.recordResult;
    return CallDirect(
      call.target,
      bytes == 0 ? call.arguments : [...call.arguments, _add(_space(bytes))],
      signature: call.signature,
      collects: heapCalls.collecting.contains(call.target),
    );
  }

  Null _writeField(
    ValueId id,
    ValueId receiver,
    int field,
    ValueId value, {
    required bool reference,
  }) {
    _definitions.add((
      id,
      StoreWord(receiver, value, .word, heapFormat.offsetOf(field)),
    ));
    if (reference && _frames == null && _covered.add(receiver)) {
      _remember(receiver, value);
    }
  }

  WordOp? _newInstance(
    ValueId id,
    int? tag,
    int fields,
    InstanceStorage storage,
  ) {
    if (storage == .heap) {
      _unwritten[id] = {for (var i = 0; i < fields; i++) i};
      if (_frames == null) return _allocate(id, tag!, fields);
      _definitions.add((id, _space(heapFormat.allocationSize(fields))));
    } else {
      _definitions.add((id, StackSpace(heapFormat.offsetOf(fields))));
    }
    if (needsClassTags && tag != null) {
      _add(StoreWord(id, _number(tag), .word));
    }
    return null;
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
