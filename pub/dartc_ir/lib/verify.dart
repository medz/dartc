/// Checks that functions in MIR and LIR are well formed.
library;

import 'dart:typed_data';

import 'lir.dart';
import 'mir.dart';
import 'ssa.dart';

enum SsaPhase() {
  frontend,
  bindingPruning,
  bindingAnalysis,
  libraryOptimization,
  functionOptimization,
  lowering,
}

/// A broken compiler invariant, identified in the phase that produced the IR.
final class SsaVerificationError(
  final SsaPhase phase,
  final Declaration declaration,
  final String reason, {
  final BlockId? block,
  final ValueId? value,
}) implements Exception {
  @override
  String toString() {
    final blockAt = block == null ? '' : ', block ${block!.index}';
    final valueAt = value == null ? '' : ', value ${value!.index}';
    return 'Invalid SSA after ${phase.name} in ${declaration.library}'
        '::${declaration.name}$blockAt$valueAt: $reason';
  }
}

Map<ValueId, int> _recordWidths(MirFunction body) => {
  for (final block in body.blocks)
    for (final (value, operation) in block.definitions)
      if (operation case ConstructRecord(:final fields))
        value: fields.length
      else if (operation
          case StaticCall(:final signature) || Invoke(:final signature)
          when signature.returnsLanes)
        value: signature.resultLanes.length,
};

void verifyMir(
  MirFunction body,
  SsaPhase phase,
  Map<Declaration, int> signatures, {
  bool structured = false,
  bool closed = false,
}) {
  final verifier = _Verifier(body, phase);
  final records = _recordWidths(body);
  verifier.verify(structured, signatures[body.declaration], (
    block,
    value,
    operation,
  ) {
    if (records.isNotEmpty && operation is! ProjectRecord) {
      for (final input in operation.inputs.where(records.containsKey)) {
        verifier.fail('expected a scalar operand', block, input);
      }
    }
    switch (operation) {
      case ProjectRecord(:final record, :final index):
        final count = records[record];
        if (count == null) {
          verifier.fail('projection requires a record', block, record);
        }
        if (index < 0 || index >= count) {
          verifier.fail(
            'record projection $index is outside $count fields',
            block,
            value,
          );
        }
      case StaticCall(:final target, :final arguments):
        verifier.call(
          block,
          value,
          target,
          arguments.length,
          signatures,
          closed,
        );
      case FunctionReference() ||
          SelectedFunction() ||
          SelectedConstant() ||
          TableOp():
        for (final target in operation.callees) {
          if (closed && !signatures.containsKey(target)) {
            verifier.fail('missing signature for ${target.name}', block, value);
          }
        }
      case ForeignCall(:final prototype, :final arguments):
        verifier.prototype(block, value, prototype, arguments.length);
      case Activate(:final target, :final arguments):
        verifier.call(
          block,
          value,
          target,
          arguments.length + 1,
          signatures,
          closed,
        );
      default:
        break;
    }
  });
  _verifyRecordResults(body, records, verifier);
}

void _verifyRecordResults(
  MirFunction body,
  Map<ValueId, int> records,
  _Verifier<MirOp> verifier,
) {
  if (records.isEmpty && !body.signature.returnsLanes) return;
  for (final block in body.blocks) {
    final end = block.end;
    if (end case Return(:final value)
        when (records[value] ?? 0) != body.signature.resultLanes.length) {
      verifier.fail('record width disagrees with the result', block.id, value);
    }
    final outputs = [
      if (end case Branch(:final condition)) condition,
      for (final edge in end.edges) ...edge.arguments,
    ];
    for (final output in outputs.where(records.containsKey)) {
      verifier.fail('a local record cannot cross a transfer', block.id, output);
    }
  }
}

void verifyLir(LirFunction body, Map<Declaration, int> signatures) {
  final verifier = _Verifier(body, SsaPhase.lowering);
  final arity = signatures[body.declaration];
  final lanes = _checkLanes(body);
  _checkVectors(body, verifier);
  verifier.verify(false, arity, (block, value, operation) {
    switch (operation) {
      case CallDirect(:final target, :final arguments, :final signature):
        final count = arguments.length + signature.unset;
        verifier.call(block, value, target, count, signatures, true);
      case CallAddress(:final arguments, abi: null):
        verifier.callback(block, value, arguments.length);
      case CallAddress(:final arguments, abi: final abi?):
        final ordinary = arguments.length - (abi.indirectResult ? 1 : 0);
        if (ordinary < 0 || abi.doubles.any((i) => i < 0 || i >= ordinary)) {
          verifier.fail('invalid foreign argument index', block, value);
        }
      case ResultLane() when !lanes.contains(value):
        verifier.fail('a result lane must follow its call', block, value);
      default:
        break;
    }
  });
}

/// Only an operation on lanes reads what another makes.
void _checkVectors(LirFunction body, _Verifier<WordOp> verifier) {
  final vectors = lanesOf(body);
  if (vectors.isEmpty) return;
  final parameters = {for (final b in body.blocks) b.id: b.parameters};
  for (final block in body.blocks) {
    for (final (id, op) in block.definitions) {
      final read = switch (op) {
        BinaryLanes(:final left, :final right) ||
        ShuffleLanes(:final left, :final right) => [left, right],
        SelectLanes() => op.inputs,
        StoreLanes(:final value) ||
        LaneWord(:final value) ||
        LaneSigns(:final value) ||
        RootLanes(:final value) ||
        WidenLanes(:final value) ||
        NarrowLanes(:final value) ||
        ShiftLanes(:final value) ||
        HighLanes(:final value) ||
        SwapLanes(:final value) ||
        SumHalves(:final value) => [value],
        _ => const <ValueId>[],
      };
      for (final input in op.inputs) {
        if (vectors.contains(input) != read.contains(input)) {
          verifier.fail('lanes and words differ', block.id, id);
        }
      }
    }
    for (final edge in block.end.edges) {
      for (final (i, argument) in edge.arguments.indexed) {
        if (vectors.contains(parameters[edge.block]![i]) !=
            vectors.contains(argument)) {
          verifier.fail('lanes and words differ', block.id, argument);
        }
      }
    }
  }
}

/// The lanes that directly follow a call with as many results.
Set<ValueId> _checkLanes(LirFunction body) {
  final lanes = <ValueId>{};
  for (final block in body.blocks) {
    ValueId? call;
    var results = 0;
    for (final (id, op) in block.definitions) {
      switch (op) {
        case ResultLane(call: final of, :final index):
          if (of == call && index > 0 && index < results) lanes.add(id);
        case CallDirect(:final signature) || CallAddress(abi: final signature?):
          (call, results) = (id, signature.resultLanes.length);
        default:
          call = null;
      }
    }
  }
  return lanes;
}

final class _Verifier<O extends Operation>(
  final FunctionBody<O> body,
  final SsaPhase phase,
) {
  /// The block of each value by its number, or -1, and its place there: -1 for
  /// a parameter and -2 for an operation without a result.
  late final _homes = _unknown(), _places = _unknown();
  late final Dominators<O> _dominators;

  /// Where each caught call has returned.
  final _returned = ValueTable<BlockId>();

  Never fail(String reason, [BlockId? block, ValueId? value]) =>
      throw SsaVerificationError(
        phase,
        body.declaration,
        reason,
        block: block,
        value: value,
      );

  void verify(
    bool structured,
    int? entryArity,
    void Function(BlockId, ValueId, O) checkOperation,
  ) {
    if (body.blocks.isEmpty) fail('the function has no entry block');
    final entry = body.blocks.first.id;
    if (entryArity != null && body.parameters.length != entryArity) {
      fail(
        'entry has ${body.parameters.length} parameters, expected $entryArity',
        entry,
      );
    }
    final blocks = BlockTable<BasicBlock<O>>(body.blockLimit);
    final order = BlockTable<int>(body.blockLimit);
    for (final (index, block) in body.blocks.indexed) {
      final id = block.id;
      if (id.index < 0) fail('negative block identifier', id);
      if (structured &&
          index > 0 &&
          body.blocks[index - 1].id.index >= id.index) {
        fail('block identifiers must increase in frontend order', id);
      }
      if (blocks[id] != null) fail('duplicate block', id);
      blocks[id] = block;
      order[id] = index;
      for (final parameter in block.parameters) {
        _define(parameter, id, -1);
      }
      for (final (position, (value, op)) in block.definitions.indexed) {
        _define(value, id, op.effects.result == .none ? -2 : position);
      }
    }
    final entered = BlockTable<int>(body.blockLimit);
    for (final block in body.blocks) {
      for (final edge in block.end.edges) {
        final target = blocks[edge.block];
        if (target == null) {
          fail('edge targets absent block ${edge.block.index}', block.id);
        }
        if (edge.block == entry) fail('edge enters the entry block', block.id);
        _checkEdge(block.id, edge, target);
        entered[edge.block] = (entered[edge.block] ?? 0) + 1;
      }
    }
    _dominators = body.dominators;
    for (final block in body.blocks) {
      if (!_dominators.reaches(block.id)) fail('unreachable block', block.id);
      _checkLastCall(block, entered);
    }
    for (final block in body.blocks) {
      final id = block.id;
      for (final (position, (value, operation)) in block.definitions.indexed) {
        for (final operand in operation.inputs) {
          _use(operand, id, position);
        }
        checkOperation(id, value, operation);
      }
      // A MIR record is one value until lowering.
      if (block.end case Return(:final value, :final rest)
          when phase == .lowering) {
        final results = body.signature.resultLanes;
        if (rest.length != (results.isEmpty ? 0 : results.length - 1)) {
          fail('wrong number of native result words', id, value);
        }
      }
      for (final input in block.end.inputs) {
        _use(input, id, block.definitions.length);
      }
      for (final edge in block.end.edges) {
        if (structured &&
            order[edge.block]! <= order[id]! &&
            !_dominators.dominates(edge.block, id)) {
          fail('back edge skips loop header ${edge.block.index}', id);
        }
      }
    }
  }

  /// What [call] defines, which must end [block].
  List<ValueId>? _results(BasicBlock<O> block, ValueId call) {
    final lanes = <ValueId>[];
    for (final (id, op) in block.definitions.reversed) {
      lanes.add(id);
      if (id == call) return op.effects.calls ? lanes : null;
      if (op is! ResultLane) return null;
    }
    return null;
  }

  void _checkLastCall(BasicBlock<O> block, BlockTable<int> entered) {
    switch (block.end) {
      case final Catch end:
        _checkCatch(block, end, entered);
      case Stop(:final call) when _results(block, call) == null:
        fail('a call that never returns must end its block', block.id, call);
      default:
    }
  }

  void _checkCatch(BasicBlock<O> block, Catch end, BlockTable<int> entered) {
    final Catch(:call, :next, :handler) = end;
    if (_results(block, call) case final results?) {
      if (end.edges.any((edge) => entered[edge.block] != 1)) {
        fail('another edge enters a destination of a caught call', block.id);
      }
      for (final result in results) {
        _returned[result] = next.block;
      }
      if (handler.arguments.any(results.contains)) {
        fail('a call that threw has no value', block.id, call);
      }
      return;
    }
    fail('a caught call must end its block', block.id, call);
  }

  void prototype(
    BlockId block,
    ValueId value,
    ForeignPrototype prototype,
    int count,
  ) {
    if (count != prototype.arguments.length) {
      fail('foreign argument count', block, value);
    }
    for (final p in prototype.arguments) {
      if (p.stack case final at?) {
        final end = at + (p.indirect ? 8 : p.storage.bytes);
        if (at < 0 || end > prototype.stackBytes || p.banks.isNotEmpty) {
          fail('invalid foreign stack argument', block, value);
        }
      } else if (p.banks.isEmpty) {
        fail('missing foreign argument register', block, value);
      }
    }
  }

  void _checkEdge(BlockId from, Edge edge, BasicBlock<O> target) {
    final actual = edge.arguments.length, expected = target.parameters.length;
    if (actual == expected) return;
    fail(
      'edge to ${target.id.index} passes $actual arguments, expected $expected',
      from,
      actual > expected ? edge.arguments[expected] : target.parameters[actual],
    );
  }

  Int32List _unknown() {
    final limit = body.valueLimit;
    return Int32List(limit)..fillRange(0, limit, -1);
  }

  void _define(ValueId value, BlockId block, int position) {
    if (value.index < 0) fail('negative value identifier', block, value);
    if (_homes[value.index] >= 0) {
      fail('value is defined more than once', block, value);
    }
    _homes[value.index] = block.index;
    _places[value.index] = position;
  }

  void _use(ValueId value, BlockId block, int position) {
    final i = value.index;
    if (i < 0 || i >= _homes.length || _homes[i] < 0) {
      fail('value is not defined', block, value);
    }
    final definedIn = BlockId(_homes[i]), definedAt = _places[i];
    if (definedAt == -2) fail('operation has no result', block, value);
    if (definedIn == block) {
      if (definedAt < position) return;
    } else if (_dominators.dominates(_returned[value] ?? definedIn, block)) {
      return;
    }
    fail('definition does not dominate the use', block, value);
  }

  void call(
    BlockId block,
    ValueId value,
    Declaration target,
    int actual,
    Map<Declaration, int> signatures,
    bool closed,
  ) {
    final expected = signatures[target];
    if (expected == null) {
      if (closed) fail('missing signature for ${target.name}', block, value);
    } else if (actual != expected) {
      fail(
        '${target.name} takes $expected arguments, got $actual',
        block,
        value,
      );
    }
  }

  void callback(BlockId block, ValueId value, int actual) {
    if (actual != 1) {
      fail('a callback takes one argument, got $actual', block, value);
    }
  }
}
