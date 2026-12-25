part of '../dartc_optimize.dart';

extension MemberCalls on LeafInliner {
  /// Expose field and binding accesses before placement. A single caller
  /// can retain an argument returned to it.
  /// No call into unanalyzed code or lazy initializer is eligible.
  Map<Declaration, MirFunction> inlineMembers({
    required int maxValues,
    Set<Declaration> initialized = const {},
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
      for (final f in _bodies.values)
        if (!f.signature.returnsLanes &&
            f.signature.references.isNotEmpty &&
            _uses[f.declaration] == 1 &&
            !f.callees.contains(f.declaration) &&
            !LeafInliner._readsFrame(f) &&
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
      final shared =
          body.callees.any((c) => ready.containsKey(c) || guards.containsKey(c))
          ? _exposed(body, maxValues, ready, guards, reads, accesses: accesses)
          : body;
      result[id] = shared;
      if (order.contains(id)) {
        ready[id] = _Leaf(shared);
        if (_projection(shared)) reads.add(id);
      }
    }
    return {for (final id in _bodies.keys) id: result[id]!};
  }

  /// [body] with the [ready] ones and [guards] in place of calls to them, and
  /// with one of several equal [reads].
  MirFunction _exposed(
    MirFunction body,
    int maxValues,
    Map<Declaration, _Leaf> ready,
    Map<Declaration, MirFunction> guards,
    Set<Declaration> reads, {
    required bool accesses,
  }) {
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
        if (op is! StaticCall || b.catches(value)) continue;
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
    return expanded.callees.any(reads.contains)
        ? _reuseReads(expanded, reads)
        : expanded;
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
      } else if (op is! ScalarOp) {
        return false;
      }
      cost++;
    }
  }
  return reads > 0 && cost <= f.parameters.length + 2;
}

bool _member(MirFunction f, Set<Declaration> initialized, bool bindings) {
  if (f.signature.returnsLanes) return false;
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
      !first.definitions.every((d) => d.$2 is ScalarOp) ||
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
        ReadBinding(:final word) ||
        WriteBinding(:final word) => initialized.contains(word.getter),
        final op => op is ScalarOp,
      },
    );

/// Each call splits its block at the original sequence point. Evaluated
/// arguments name the callee inputs and every return supplies the single
/// parameter of the continuation. Preserve source block order for loop proofs.
MirFunction _splice(MirFunction body, Map<ValueId, MirFunction> calls) {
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
      final input = {
        for (final (i, p) in callee.parameters.indexed) p: args[i],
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
          defs.add((use(v), instruction.withInputs(use)));
        }
        emit(switch (inner.end) {
          Return(:final value) => Jump(Edge(join, [use(value)])),
          final end => mapTransfer(end, use, (target) => names[target]!),
        }, cold: inner.cold);
      }
      parameters = [id];
      offset += callee.valueLimit;
    }
    emit(mapTransfer(b.end, (v) => v, (target) => starts[target]!));
  }
  return body.withBlocks(blocks);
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
          final op => op is ScalarOp,
        },
      ),
    );

typedef _ReadKey = (Declaration, ValueId);

/// Only an identical reaching result on every predecessor is reusable.
/// Forget everything at a back edge and on unknown effects. Stores into
/// a fresh object created since the last read cannot alias its receiver.
MirFunction _reuseReads(MirFunction body, Set<Declaration> reads) {
  final incoming = body.incoming;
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
          if (op is! ScalarOp) facts.clear();
      }
    }
    out[block.id] = facts;
  }
  if (aliases.isEmpty) return body;
  return body.withBlocks([
    for (final b in body.blocks)
      b.changed(
        definitions: [
          for (final (id, op) in b.definitions)
            if (!aliases.containsKey(id)) (id, op.withInputs(use)),
        ],
        end: mapTransfer(b.end, use),
      ),
  ]);
}
