part of '../dartc_optimize.dart';

/// A straight-line computation or one guarded field access can end at
/// its caller's continuation. No callback, allocation, binding or write
/// can observe an intermediate result. The target also checks the frame.
bool isLeafExpression(MirFunction f) {
  var guarded = false;
  for (final b in f.blocks) {
    if (b.end is Branch) {
      if (guarded) return false;
      guarded = true;
    }
    if (b.end.edges.any((e) => e.block.index <= b.id.index)) return false;
    for (final (_, op) in b.definitions) {
      if (!_arithmetic(op) && op is! ReadField && op is! ClassTag) return false;
    }
  }
  return !f.signature.carriesRecords;
}

extension MemberCalls on LeafInliner {
  /// Expose field and binding accesses before placement. A single caller
  /// can retain an argument returned to it, or carry state around a loop.
  /// No call into unanalyzed code or lazy initializer is eligible.
  Map<Declaration, MirFunction> inlineMembers({
    required int maxValues,
    Set<Declaration> initialized = const {},
    bool closed = false,
  }) {
    final accessors = {
      if (initialized.isNotEmpty)
        for (final f in _bodies.values)
          if (f.bindingWords.any((w) => initialized.contains(w.getter)))
            f.declaration,
    };
    final candidates = [
      for (final f in _bodies.values)
        if (_member(f, initialized, accessors.isNotEmpty)) f.declaration,
    ];
    final guards = {
      if (closed)
        for (final f in _bodies.values)
          if (!f.signature.carriesRecords &&
              f.signature.references.isNotEmpty &&
              _uses[f.declaration] == 1 &&
              !f.callees.contains(f.declaration) &&
              _guardedReturn(f))
            f.declaration: f,
    };
    final order = calleeOrder(candidates, (id) => _bodies[id]!.callees);
    if (order.isEmpty && guards.isEmpty) return _bodies;
    final reads = <Declaration>{};
    final ready = <Declaration, _Leaf>{};
    final result = <Declaration, MirFunction>{};
    for (final id in order.followedBy(
      _bodies.keys.where((id) => !order.contains(id)),
    )) {
      final body = _bodies[id]!;
      final accesses = body.callees.any(accessors.contains);
      if (accesses) accessors.add(id);
      final exposed = _inline(body, maxValues, (op) {
        final callee = ready[op.target];
        if (callee == null || callee.body.blocks.length != 1) return null;
        return accesses || callee.body.signature.references.isNotEmpty
            ? callee
            : null;
      }, expose: true);
      final calls = <ValueId, MirFunction>{};
      var next = exposed.valueLimit;
      for (final b in exposed.blocks) {
        for (final (value, op) in b.definitions) {
          if (op is! StaticCall) continue;
          final f = ready[op.target]?.body ?? guards[op.target];
          if (f == null ||
              f.blocks.length == 1 ||
              _uses[op.target] != 1 && !_smallRead(f) ||
              next + f.valueLimit > maxValues) {
            continue;
          }
          calls[value] = f;
          next += f.valueLimit;
        }
      }
      final expanded = calls.isEmpty ? exposed : _splice(exposed, calls);
      final shared = expanded.callees.any(reads.contains)
          ? _reuseReads(expanded, reads)
          : expanded;
      result[id] = accesses ? _carryBindings(shared, maxValues) : shared;
      if (order.contains(id)) {
        ready[id] = _Leaf(shared);
        if (_projection(shared)) reads.add(id);
      }
    }
    return {for (final id in _bodies.keys) id: result[id]!};
  }
}

// A guarded field load can cost less than passing the arguments, calling
// and returning. Literal operands and jumps to the continuation are free.
bool _smallRead(MirFunction f) {
  var cost = 0, reads = 0;
  for (final b in f.blocks) {
    if (b.end is Branch) cost++;
    for (final (_, op) in b.definitions) {
      if (op is IntLiteral || op is NullLiteral) continue;
      if (op is ReadField) {
        reads++;
      } else if (!_arithmetic(op)) {
        return false;
      }
      cost++;
    }
  }
  return reads > 0 && cost <= f.parameters.length + 2;
}

bool _member(MirFunction f, Set<Declaration> initialized, bool bindings) {
  if (f.signature.carriesRecords) return false;
  final wraps =
      f.signature.returnsReference &&
      f.blocks.any((b) => b.definitions.any((d) => d.$2 is ToGeneral));
  return (f.signature.references.isNotEmpty ||
          wraps ||
          bindings && f.blocks.length == 1) &&
      f.blocks.every((b) => _accesses(b, initialized));
}

/// A single-use check whose passing path just returns. Inline both
/// arms at the original call, so the fallback retains all its effects.
/// Only the original body is copied. Its callees need not be candidates.
bool _guardedReturn(MirFunction f) {
  final first = f.blocks.first;
  if (first.end is! Branch ||
      !first.definitions.every((d) => _arithmetic(d.$2)) ||
      f.blocks.any(
        (b) => b.end.edges.any((e) => e.block.index <= b.id.index),
      )) {
    return false;
  }
  final targets = {
    for (final e in f.shortcutTransfers().blocks.first.end.edges) e.block,
  };
  final returns = _Returns(f, throughJoins: true);
  return f.blocks.any(
    (b) =>
        targets.contains(b.id) &&
        returns.value(b.end) != null &&
        b.definitions.every((d) => d.$2 is NullLiteral || d.$2 is IntLiteral),
  );
}

bool _accesses(BasicBlock<MirOp> b, Set<Declaration> initialized) =>
    b.end.edges.every((e) => e.block.index > b.id.index) &&
    b.definitions.every(
      (d) => switch (d.$2) {
        ReadField() ||
        WriteField() ||
        ClassTag() ||
        StaticCall() ||
        ToGeneral() ||
        ConstantReference() => true,
        ReadBinding(:final word) || WriteBinding(:final word) =>
          !word.bound && initialized.contains(word.getter),
        final op => _arithmetic(op),
      },
    );

/// Each call splits its block at the original sequence point. Evaluated
/// arguments name the callee inputs and every return supplies the single
/// parameter of the continuation. With a proven sole normal result, bind
/// it directly and keep the other, terminating exits on their own paths.
/// Preserve source block order for loop proofs.
MirFunction _splice(
  MirFunction body,
  Map<ValueId, MirFunction> calls, {
  Map<ValueId, ValueId> normal = const {},
}) {
  var block = 0, offset = body.valueLimit;
  final starts = <BlockId, BlockId>{};
  for (final b in body.blocks) {
    starts[b.id] = BlockId(block++);
    for (final (id, _) in b.definitions) {
      block += calls[id]?.blocks.length ?? 0;
    }
  }
  final blocks = <BasicBlock<MirOp>>[];
  for (final b in body.blocks) {
    var parameters = b.parameters;
    var defs = <(ValueId, MirOp)>[];
    void emit(Transfer end, {bool cold = false}) {
      blocks.add(
        BasicBlock(
          BlockId(blocks.length),
          parameters,
          defs,
          end,
          cold: b.cold || cold,
        ),
      );
      defs = [];
    }

    for (final (id, op) in b.definitions) {
      final callee = calls[id];
      if (callee == null) {
        defs.add((id, op));
        continue;
      }
      final args = (op as StaticCall).arguments;
      final result = normal[id];
      final input = {
        for (final (i, p) in callee.parameters.indexed) p: args[i],
        ?result: id,
      };
      final names = {
        for (final (i, inner) in callee.blocks.indexed)
          inner.id: BlockId(blocks.length + i),
      };
      final join = BlockId(blocks.length + callee.blocks.length);
      ValueId use(ValueId v) => input[v] ?? ValueId(offset + v.index);
      for (final inner in callee.blocks) {
        if (inner != callee.blocks.first) {
          parameters = inner.parameters.map(use).toList();
        }
        for (final (v, instruction) in inner.definitions) {
          defs.add((use(v), mapMirInputs(instruction, use)));
        }
        emit(switch (inner.end) {
          Return(:final value) when result != null =>
            value == result ? Jump(Edge(join)) : Return(use(value)),
          Return(:final value) => Jump(Edge(join, [use(value)])),
          final end => mapTransfer(end, use, (target) => names[target]!),
        }, cold: inner.cold);
      }
      parameters = result == null ? [id] : [];
      offset += callee.valueLimit;
    }
    emit(mapTransfer(b.end, (v) => v, (target) => starts[target]!));
  }
  return body.withBlocks(blocks);
}

/// Carry the last store across a loop with no call or other observer.
/// Move only the first raw load. The initial word is always readable, and
/// stores still happen on exactly the original paths, even at zero trips.
MirFunction _carryBindings(MirFunction body, int maxValues) {
  if (body.bindingWords.isEmpty) return body;
  final graph = _LoopGraph(body);
  final changed = <BlockId, BasicBlock<MirOp>>{};
  var next = body.valueLimit;
  for (final step in body.blocks) {
    if (step.end case Jump(edge: final back)
        when back.block.index < step.id.index &&
            graph.incoming[step.id]?.length == 1) {
      final head = graph.blocks[back.block]!;
      if (head.end is! Branch ||
          graph.incoming[step.id]!.single != head ||
          !head.definitions.every((d) => _arithmetic(d.$2))) {
        continue;
      }
      final entries = graph.incoming[head.id]!;
      if (entries.length != 2) continue;
      final before = entries.firstWhere((b) => b != step);
      if (before.end is! Jump || before.id.index >= head.id.index) continue;
      final entry = (before.end as Jump).edge;
      final loads = <BindingWord, ValueId>{}, stores = <BindingWord, ValueId>{};
      for (final (id, op) in step.definitions) {
        if (op is WriteBinding) {
          stores[op.word] = op.value;
        } else if (op is ReadBinding) {
          if (!stores.containsKey(op.word)) {
            loads.putIfAbsent(op.word, () => id);
          }
        } else if (!_arithmetic(op)) {
          loads.clear();
          break;
        }
      }
      loads.removeWhere((word, _) => !stores.containsKey(word));
      if (loads.isEmpty || next + loads.length > maxValues) continue;
      final start = [
        for (final word in loads.keys) (ValueId(next++), ReadBinding(word)),
      ];
      final moved = loads.values.toSet();
      changed[before.id] = BasicBlock(
        before.id,
        before.parameters,
        [...before.definitions, ...start],
        Jump(Edge(head.id, [...entry.arguments, for (final d in start) d.$1])),
        cold: before.cold,
      );
      changed[head.id] = BasicBlock(
        head.id,
        [...head.parameters, ...moved],
        head.definitions,
        head.end,
        cold: head.cold,
      );
      changed[step.id] = BasicBlock(
        step.id,
        step.parameters,
        step.definitions.where((d) => !moved.contains(d.$1)),
        Jump(
          Edge(head.id, [
            ...back.arguments,
            for (final w in loads.keys) stores[w]!,
          ]),
        ),
        cold: step.cold,
      );
    }
  }
  return changed.isEmpty
      ? body
      : body.withBlocks([for (final b in body.blocks) changed[b.id] ?? b]);
}

/// Only a receiver's tag and scalar fields are stable across collection.
/// A reference field could be weak. Candidate edges already point forward.
bool _projection(MirFunction body) =>
    body.parameters.length == 1 &&
    body.signature.references.contains(0) &&
    !body.signature.returnsReference &&
    body.blocks.every(
      (b) => b.definitions.every(
        (d) => switch (d.$2) {
          ReadField(:final receiver, reference: false) ||
          ClassTag(:final receiver) => receiver == body.parameters.single,
          final op => _arithmetic(op),
        },
      ),
    );

typedef _ReadKey = (Declaration, ValueId);

/// Only an identical reaching result on every predecessor is reusable.
/// Forget everything at a back edge and on unknown effects. Stores into
/// a fresh object created since the last read cannot alias its receiver.
MirFunction _reuseReads(MirFunction body, Set<Declaration> reads) {
  final incoming = _LoopGraph(body).incoming;
  final out = <BlockId, Map<_ReadKey, ValueId>>{};
  final aliases = <ValueId, ValueId>{};
  ValueId use(ValueId id) => aliases[id] ?? id;
  for (final block in body.blocks) {
    final preds = incoming[block.id] ?? const [];
    final facts = <_ReadKey, ValueId>{};
    if (preds.isNotEmpty) {
      facts.addAll(out[preds.first.id] ?? const {});
      for (final b in preds.skip(1)) {
        facts.removeWhere((k, value) => out[b.id]?[k] != value);
      }
    }
    final fresh = <ValueId>{};
    for (final (id, op) in block.definitions) {
      switch (op) {
        case StaticCall(:final target, :final arguments)
            when reads.contains(target):
          final key = (target, use(arguments.single));
          final earlier = facts.putIfAbsent(key, () => id);
          if (earlier != id) aliases[id] = earlier;
          fresh.clear();
        case NewInstance():
          fresh.add(id);
        case WriteField(:final receiver) when fresh.contains(receiver):
        case ReadField() || ClassTag() || IdentityHash():
          break;
        default:
          if (!_arithmetic(op)) facts.clear();
      }
    }
    out[block.id] = facts;
  }
  if (aliases.isEmpty) return body;
  return body.withBlocks([
    for (final b in body.blocks)
      BasicBlock(
        b.id,
        b.parameters,
        [
          for (final (id, op) in b.definitions)
            if (!aliases.containsKey(id)) (id, mapMirInputs(op, use)),
        ],
        mapTransfer(b.end, use, (id) => id),
        cold: b.cold,
      ),
  ]);
}
