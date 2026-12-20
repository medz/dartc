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
  for (final p in body.signature.recordParameters.entries)
    body.parameters[p.key]: p.value,
  for (final block in body.blocks)
    for (final (value, operation) in block.definitions)
      if (operation case ConstructRecord(:final fields))
        value: fields.length
      else if (operation
          case StaticCall(signature: CallSignature(:final recordResult))
          when recordResult != 0)
        value: recordResult,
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
  verifier.verify(mirInputs, structured, signatures[body.declaration], (
    block,
    value,
    operation,
  ) {
    if (records.isNotEmpty &&
        operation is! ProjectRecord &&
        operation is! StaticCall &&
        operation is! Invoke) {
      for (final input in mirInputs(operation).where(records.containsKey)) {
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
      case StaticCall(:final target, :final arguments, :final signature):
        if (records.isNotEmpty || signature.recordParameters.isNotEmpty) {
          for (final (i, argument) in arguments.indexed) {
            if (records[argument] != signature.recordParameters[i]) {
              verifier.fail(
                'record width disagrees with parameter $i of ${target.name}',
                block,
                argument,
              );
            }
          }
        }
        verifier.call(
          block,
          value,
          target,
          arguments.length,
          signatures,
          closed,
        );
      case FunctionReference(:final target):
        verifier.call(block, value, target, 1, signatures, closed);
      case ForeignCall(:final prototype, :final arguments):
        verifier.prototype(block, value, prototype, arguments.length);
      case Invoke(:final arguments):
        verifier.callback(block, value, arguments.length);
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
  if (records.isEmpty && body.signature.recordResult == 0) return;
  for (final block in body.blocks) {
    final end = block.end;
    if (end case Return(:final value)
        when (records[value] ?? 0) != body.signature.recordResult) {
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
  late final definitions = body.indexDefinitions();
  verifier.verify(
    operandsOf,
    false,
    arity == null ? null : arity + (body.signature.recordResult == 0 ? 0 : 1),
    (block, value, operation) {
      switch (operation) {
        case CallDirect(:final target, :final arguments, :final signature):
          verifier.call(
            block,
            value,
            target,
            arguments.length - (signature.recordResult == 0 ? 0 : 1),
            signatures,
            true,
          );
        case CallAddress(:final arguments, abi: null):
          verifier.callback(block, value, arguments.length);
        case CallAddress(:final arguments, abi: final abi?, :final destination):
          final ordinary = arguments.length - (abi.indirectResult ? 1 : 0);
          if (ordinary < 0 || abi.doubles.any((i) => i < 0 || i >= ordinary)) {
            verifier.fail('invalid foreign argument index', block, value);
          }
          if ((destination == null) != abi.resultBanks.isEmpty) {
            verifier.fail('missing or unexpected result storage', block, value);
          }
          if (destination != null) {
            final space = definitions[destination];
            final bytes = abi.resultBanks.length * abi.resultStride;
            if (space is! StackSpace || bytes > ((space.bytes + 7) & -8)) {
              verifier.fail('invalid native result area', block, value);
            }
          }
        default:
          break;
      }
    },
  );
}

final class _Verifier<O>(final FunctionBody<O> body, final SsaPhase phase) {
  final _definitions = <ValueId, (BlockId, int?)>{};
  final _parents = <BlockId, BlockId>{};

  Never fail(String reason, [BlockId? block, ValueId? value]) =>
      throw SsaVerificationError(
        phase,
        body.declaration,
        reason,
        block: block,
        value: value,
      );

  void verify(
    Iterable<ValueId> Function(O) inputs,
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
    final blocks = <BlockId, BasicBlock<O>>{};
    final order = <BlockId, int>{};
    for (final (index, block) in body.blocks.indexed) {
      final id = block.id;
      if (id.index < 0) fail('negative block identifier', id);
      if (structured &&
          index > 0 &&
          body.blocks[index - 1].id.index >= id.index) {
        fail('block identifiers must increase in frontend order', id);
      }
      if (blocks.containsKey(id)) fail('duplicate block', id);
      blocks[id] = block;
      order[id] = index;
      for (final parameter in block.parameters) {
        _define(parameter, id, -1);
      }
      for (final (position, (value, op)) in block.definitions.indexed) {
        _define(value, id, _hasResult(op) ? position : null);
      }
    }
    final predecessors = {for (final id in blocks.keys) id: <BlockId>[]};
    for (final block in body.blocks) {
      for (final edge in block.end.edges) {
        final target = blocks[edge.block];
        if (target == null) {
          fail('edge targets absent block ${edge.block.index}', block.id);
        }
        if (edge.block == entry) fail('edge enters the entry block', block.id);
        _checkEdge(block.id, edge, target);
        predecessors[edge.block]!.add(block.id);
      }
    }
    _findDominators(blocks, predecessors, entry);
    for (final block in body.blocks) {
      final id = block.id;
      for (final (position, (value, operation)) in block.definitions.indexed) {
        for (final operand in inputs(operation)) {
          _use(operand, id, position);
        }
        checkOperation(id, value, operation);
      }
      if (block.end case Return(:final value, :final rest)) {
        final results = body.signature.resultBanks;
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
            !_dominates(edge.block, id)) {
          fail('back edge skips loop header ${edge.block.index}', id);
        }
      }
    }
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

  // These operations have identities for scheduling but no result.
  bool _hasResult(O op) => switch (op) {
    ForeignWrite() ||
    WriteField() ||
    WriteCell() ||
    WriteByte() ||
    FillBits() ||
    KeepAlive() ||
    StoreWord() ||
    RetainReference() => false,
    _ => true,
  };

  void _define(ValueId value, BlockId block, int? position) {
    if (value.index < 0) fail('negative value identifier', block, value);
    if (_definitions.containsKey(value)) {
      fail('value is defined more than once', block, value);
    }
    _definitions[value] = (block, position);
  }

  void _use(ValueId value, BlockId block, int position) {
    final definition = _definitions[value];
    if (definition == null) fail('value is not defined', block, value);
    final (definedIn, definedAt) = definition;
    if (definedAt == null) fail('operation has no result', block, value);
    if (definedIn == block) {
      if (definedAt < position) return;
    } else if (_dominates(definedIn, block)) {
      return;
    }
    fail('definition does not dominate the use', block, value);
  }

  bool _dominates(BlockId ancestor, BlockId block) {
    while (block != ancestor && _parents[block] != block) {
      block = _parents[block]!;
    }
    return block == ancestor;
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

  void _findDominators(
    Map<BlockId, BasicBlock<O>> blocks,
    Map<BlockId, List<BlockId>> predecessors,
    BlockId entry,
  ) {
    final visited = <BlockId>{entry}, postorder = <BlockId>[];
    final pending = [(entry, blocks[entry]!.end.edges.iterator)];
    while (pending.isNotEmpty) {
      final (id, successors) = pending.last;
      if (!successors.moveNext()) {
        postorder.add(id);
        pending.removeLast();
      } else {
        final next = successors.current.block;
        if (visited.add(next)) {
          pending.add((next, blocks[next]!.end.edges.iterator));
        }
      }
    }
    for (final id in blocks.keys) {
      if (!visited.contains(id)) fail('unreachable block', id);
    }
    final rank = {for (final (i, id) in postorder.indexed) id: i};
    BlockId commonParent(BlockId a, BlockId b) {
      while (a != b) {
        if (rank[a]! < rank[b]!) {
          a = _parents[a]!;
        } else {
          b = _parents[b]!;
        }
      }
      return a;
    }

    // Reverse postorder gives a known predecessor before every non-entry block.
    _parents[entry] = entry;
    for (var changed = true; changed;) {
      changed = false;
      for (final block in postorder.reversed.skip(1)) {
        final parent = predecessors[block]!
            .where(_parents.containsKey)
            .reduce(commonParent);
        if (_parents[block] != parent) {
          _parents[block] = parent;
          changed = true;
        }
      }
    }
  }
}
