part of '../dartc_optimize.dart';

/// Turns a function whose calls to itself are only returned in a field of
/// an object made right after the call into a loop. Where the call was, the
/// object is made and linked into the field left open by the object made
/// before, and the loop goes on with the call's arguments; a return writes
/// its value into the open field instead. A holder made on entry takes the
/// first object, which the function returns. No object is reachable before
/// the function returns, so the order they are made in cannot be observed,
/// and the loop takes no stack.
MirFunction _constructInLoops(MirFunction body) {
  final counted = _countedConstruction(body);
  if (counted != null) return counted;
  final found = _constructedCalls(body);
  if (found == null) return body;
  final (:calls, :field, :object) = found;
  var next = body.valueLimit;
  ValueId fresh() => ValueId(next++);
  final first = body.blocks.first.id;
  final entry = BlockId(body.blockLimit);
  final parameters = [for (final _ in body.parameters) fresh()];
  final holder = fresh();
  Edge carry(Edge edge, ValueId carried, ValueId hole) =>
      Edge(edge.block, [...edge.arguments, carried, hole]);
  final blocks = <BasicBlock<MirOp>>[
    BasicBlock(entry, parameters, [
      (holder, object),
    ], Jump(Edge(first, [...parameters, holder, holder]))),
  ];
  for (final block in body.blocks) {
    final (carried, hole) = (fresh(), fresh());
    final definitions = <(ValueId, MirOp)>[];
    void link(ValueId value) => definitions.add((
      fresh(),
      WriteField(hole, field, value, reference: true),
    ));
    final Transfer end;
    if (calls[block.id] case (:final call, :final made, :final arguments)) {
      for (final (id, op) in block.definitions) {
        if (id == call || op is WriteField && op.value == call) continue;
        definitions.add((id, op));
      }
      link(made);
      end = Jump(Edge(first, [...arguments, carried, made]));
    } else {
      definitions.addAll(block.definitions);
      end = switch (block.end) {
        Return(:final value) => () {
          link(value);
          final result = fresh();
          definitions.add((result, ReadField(carried, field, reference: true)));
          return Return(result);
        }(),
        final other => other.mapEdges((edge) => carry(edge, carried, hole)),
      };
    }
    blocks.add(
      BasicBlock(
        block.id,
        [...block.parameters, carried, hole],
        definitions,
        end,
      ),
    );
  }
  return body.withBlocks(blocks);
}

/// The blocks that return an object made right after a call to the function
/// itself, holding the call's result in one field, with the call, the
/// object and the call's arguments; the field, the same in each; and the
/// object's operation. Null unless every call to itself is one of them.
({
  Map<BlockId, ({ValueId call, ValueId made, List<ValueId> arguments})> calls,
  int field,
  MirOp object,
})?
_constructedCalls(MirFunction body) {
  final signature = body.signature;
  if (signature.returnsLanes ||
      !signature.returnsReference ||
      _makesFrameStorage(body)) {
    return null;
  }
  final self = body.declaration;
  final uses = <ValueId, int>{};
  for (final block in body.blocks) {
    for (final (_, op) in block.definitions) {
      for (final input in op.inputs) {
        uses[input] = (uses[input] ?? 0) + 1;
      }
    }
  }
  final returning = _Returns(body);
  final calls =
      <BlockId, ({ValueId call, ValueId made, List<ValueId> arguments})>{};
  int? field;
  MirOp? object;
  var selfCalls = 0;
  for (final block in body.blocks) {
    final definitions = block.definitions;
    final at = definitions.indexWhere(
      (d) => d.$2 is StaticCall && (d.$2 as StaticCall).target == self,
    );
    if (at < 0) continue;
    selfCalls += definitions
        .where((d) => d.$2 is StaticCall && (d.$2 as StaticCall).target == self)
        .length;
    final (call, callOp as StaticCall) = definitions[at];
    final rest = definitions.sublist(at + 1);
    if (rest.isEmpty || uses[call] != 1) return null;
    final (made, makeOp) = rest.first;
    if (makeOp case NewInstance(storage: != InstanceStorage.frame)) {
    } else {
      return null;
    }
    final returned = returning.value(block.end);
    if (returned != made) return null;
    final into = _openField(rest.skip(1), made, call, uses);
    if (into == null || (field != null && field != into)) return null;
    field = into;
    object ??= makeOp;
    calls[block.id] = (call: call, made: made, arguments: callOp.arguments);
  }
  if (calls.isEmpty || selfCalls != calls.length) return null;
  return (calls: calls, field: field!, object: object!);
}

/// The field of [made] that the last store of [call] writes, when what
/// follows the object's making only writes its fields or makes unused
/// literals and no later store overwrites that field.
int? _openField(
  Iterable<(ValueId, MirOp)> following,
  ValueId made,
  ValueId call,
  Map<ValueId, int> uses,
) {
  int? into;
  for (final (id, op) in following) {
    if (op case WriteField(:final receiver, :final value, field: final i)
        when receiver == made) {
      if (value == call) {
        into = i;
      } else if (i == into) {
        return null;
      }
    } else if (op is! IntLiteral && op is! NullLiteral || uses[id] != null) {
      return null;
    }
  }
  return into;
}

/// A pure descending recursion can build in return order. The only
/// observation of the fresh object is its return with a completed link.
/// Even an allocation made on entry can move past the recursive call.
MirFunction? _countedConstruction(MirFunction body) {
  final entry = body.blocks.first;
  final signature = body.signature;
  if (entry.parameters.length != 1 ||
      signature.returnsLanes ||
      !signature.returnsReference ||
      signature.references.isNotEmpty ||
      signature.doubles.isNotEmpty) {
    return null;
  }
  final n = entry.parameters.single;
  if ((entry.definitions, entry.end)
      case (
        [
          (final key, IntLiteral(value: final stop)),
          (final test, WordEquals(:final left, :final right)),
        ],
        Branch(:final condition, :final yes, :final no),
      )
      when condition == test &&
          (left == n && right == key || right == n && left == key)) {
    final base = body.blocks.firstWhere((b) => b.id == yes.block);
    final step = body.blocks.firstWhere((b) => b.id == no.block);
    final returns = _Returns(body);
    if (base.parameters.isNotEmpty || step.parameters.isNotEmpty) return null;
    final result = returns.value(base.end), made = returns.value(step.end);
    if (made == null || result == null) return null;
    if (stop == 0 &&
        base.definitions.length == 1 &&
        base.definitions.single.$2 is NullLiteral &&
        result == base.definitions.single.$1) {
      final chain = _chainStep(body, step, n, key, made);
      if (chain == null) return null;
      return body.withBlocks([
        BasicBlock(entry.id, [n], [(made, chain)], Return(made)),
      ]);
    }
    if (!base.definitions.any((d) => d.$1 == result && d.$2 is NewInstance) ||
        base.definitions.any(
          (d) => !_initializer(d.$2) || d.$2.inputs.contains(test),
        )) {
      return null;
    }
    final delta = _commonShift(body, step, n);
    if (delta == null) return null;
    return _terminalCalls(body, base, step, result, made, key, stop + delta);
  }
  return null;
}

NewChain? _chainStep(
  MirFunction body,
  BasicBlock<MirOp> step,
  ValueId n,
  ValueId zero,
  ValueId made,
) {
  final node = _ChainNode(made, n)..constants[zero] = 0;
  ValueId? smaller, tail;
  for (final (id, op) in step.definitions) {
    switch (op) {
      case IntSubtract(:final left, :final right)
          when left == n && node.constants[right] == 1:
        smaller = id;
      case StaticCall(:final target, arguments: [final argument])
          when tail == null &&
              target == body.declaration &&
              argument == smaller:
        tail = id;
      default:
        if (!node.takes(id, op, rest: tail)) return null;
    }
  }
  return node.chain(n);
}

/// Repeated calls with the same descending argument reach the base case
/// together. Share the comparison, never the fresh result. Keep the
/// original path for every other input and expand only the terminal step.
MirFunction _terminalCalls(
  MirFunction f,
  BasicBlock<MirOp> base,
  BasicBlock<MirOp> step,
  ValueId result,
  ValueId made,
  ValueId key,
  int threshold,
) {
  final entry = f.blocks.first;
  final n = entry.parameters.single;
  final Branch(condition: test, :yes, :no) = entry.end as Branch;
  var next = f.valueLimit;
  ValueId fresh() => ValueId(next++);
  final guard = BlockId(f.blockLimit);
  final direct = BlockId(guard.index + 1);
  final limit = fresh(), last = fresh();
  final ds = <(ValueId, MirOp)>[];
  final ids = <ValueId, ValueId>{};
  void copy(ValueId id, MirOp op) {
    final actual = op.withInputs((v) => ids[v] ?? v);
    final renamed = fresh();
    ds.add((renamed, actual));
    ids[id] = renamed;
  }

  for (final (id, op) in step.definitions) {
    if (op is StaticCall) {
      ids[n] = key;
      for (final (v, init) in base.definitions) {
        copy(v, init);
      }
      ids.remove(n);
      ids[id] = ids[result]!;
    } else {
      copy(id, op);
    }
  }
  return f.withBlocks([
    BasicBlock(
      entry.id,
      entry.parameters,
      entry.definitions,
      Branch(test, yes, Edge(guard)),
    ),
    BasicBlock(guard, [], [
      (limit, IntLiteral(threshold)),
      (last, WordEquals(n, limit)),
    ], Branch(last, Edge(direct), no)),
    BasicBlock(direct, [], ds, Return(ids[made] ?? made)),
    ...f.blocks.skip(1),
  ]);
}

bool _initializer(MirOp op) => switch (op) {
  NullLiteral() ||
  IntLiteral() ||
  NewInstance(storage: != InstanceStorage.frame) ||
  WriteField() => true,
  _ => false,
};

int? _commonShift(MirFunction body, BasicBlock<MirOp> step, ValueId n) {
  final constants = <ValueId, int>{}, shifts = <ValueId, int>{};
  var calls = 0;
  int? delta;
  for (final (id, op) in step.definitions) {
    switch (op) {
      case IntLiteral(:final value):
        constants[id] = value;
      case IntSubtract(:final left, :final right)
          when left == n && constants.containsKey(right):
        shifts[id] = constants[right]!;
      case StaticCall(:final target, arguments: [final argument])
          when target == body.declaration:
        final offset = shifts[argument];
        if (offset == null || offset == 0 || delta != null && delta != offset) {
          return null;
        }
        delta = offset;
        calls++;
      default:
        if (!_initializer(op)) return null;
    }
  }
  return calls < 2 ? null : delta;
}

/// What a block writes into the instance [made] of a chain, where it has
/// [index].
final class _ChainNode(final ValueId made, final ValueId index) {
  final constants = <ValueId, int>{};
  int? _tag, _link;
  late final List<int?> _words;

  /// Whether the definition of [id] is a constant, makes the instance or
  /// writes a field: once the [rest] of the chain, else its index or a constant.
  bool takes(ValueId id, MirOp op, {required ValueId? rest}) {
    switch (op) {
      case IntLiteral(:final value):
        constants[id] = value;
      case NullLiteral():
        constants[id] = 0;
      case NewInstance(
            :final classTag?,
            :final fields,
            storage: != InstanceStorage.frame,
          )
          when id == made:
        _tag = classTag;
        _words = List.filled(fields, 0);
      case WriteField(
            :final receiver,
            :final field,
            :final value,
            :final reference,
          )
          when receiver == made && _tag != null && field != _link:
        if (value == rest && reference && _link == null) {
          _link = field;
        } else if (value == index && !reference) {
          _words[field] = null;
        } else if (constants[value] case final word?
            when !reference || word == 0) {
          _words[field] = word;
        } else {
          return false;
        }
      default:
        return false;
    }
    return true;
  }

  /// The chain of [length] such instances, if they are linked.
  NewChain? chain(ValueId length) => switch ((_tag, _link)) {
    (final tag?, final link?) => NewChain(length, tag, link, _words),
    _ => null,
  };
}
