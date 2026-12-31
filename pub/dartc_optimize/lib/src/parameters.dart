part of '../dartc_optimize.dart';

extension DirectArguments on LeafInliner {
  /// Once only reachable functions remain, drop unread arguments and give
  /// each callee the literals that all of its callers agree on. A function
  /// taken as a value keeps its original calling convention.
  void trimArguments(Iterable<List<Declaration>> levels) {
    final entries = {
      ...roots,
      floatingString,
      uncaughtObject,
      // A worker takes its counter and invariant arguments in their original
      // positions. The range planner still needs them after inlining.
      for (final MapEntry(:key, :value) in _counts.entries)
        if (value.isCounted) key,
    };
    final same = _commonArguments(_bodies, entries);
    if (same.isEmpty) return;
    final taken = <Declaration, List<int>>{};
    MirOp change(ValueId _, MirOp op) {
      if (op case StaticCall(:final target, :final arguments)) {
        if (taken[target] case final keep?
            when keep.length < arguments.length) {
          return StaticCall(
            target,
            [for (final i in keep) arguments[i]],
            signature: _taking(op.signature, keep),
            classTag: op.classTag,
            fails: op.fails,
            line: op.line,
          );
        }
      }
      return op;
    }

    MirFunction shorten(MirFunction body) {
      if (taken.isEmpty || !body.callees.any(taken.containsKey)) return body;
      List<BasicBlock<MirOp>>? blocks;
      for (final (i, b) in body.blocks.indexed) {
        if (!b.has(.call)) continue;
        final next = b.replacing(change);
        if (!identical(next, b)) (blocks ??= [...body.blocks])[i] = next;
      }
      return blocks == null ? body : _trimJoins(body, blocks);
    }

    // Shorten calls before asking what the caller uses. A parameter can
    // have served only to convert a value passed on to another function.
    for (final level in levels) {
      for (final target in level) {
        final literals = same[target];
        if (literals == null || entries.contains(target)) continue;
        final body = _bodies[target] = shorten(_bodies[target]!);
        final keep = <int>[];
        for (final (i, p) in body.parameters.indexed) {
          if (body.usesOf(p) == 0) {
            literals[i] = null;
          } else if (literals[i] == null) {
            keep.add(i);
          }
        }
        if (keep.length != literals.length) taken[target] = keep;
      }
    }
    if (taken.isEmpty) return;

    // Also update entries and calls in cycles. A call already shortened in
    // the first pass has the new arity, so it keeps its remaining arguments.
    _bodies.updateAll((id, f) {
      final body = shorten(f);
      final keep = taken[id];
      if (keep == null) return body;
      return _trimEntry(body, keep, same[id]!);
    });
  }
}

MirFunction _trimEntry(MirFunction body, List<int> keep, List<MirOp?> same) {
  final ps = body.parameters;
  final local = [
    for (final (i, op) in same.indexed)
      if (op != null) (ps[i], op),
  ];
  final first = body.blocks.first;
  final next = MirFunction(body.declaration, [
    first.changed(
      parameters: [for (final i in keep) ps[i]],
      definitions: local.isEmpty ? null : [...local, ...first.definitions],
    ),
    ...body.blocks.skip(1),
  ], signature: _taking(body.signature, keep));
  return local.isEmpty ? next : _numberValues(next);
}

/// A position keeps its literal only while all calls agree on it.
Map<Declaration, List<MirOp?>> _commonArguments(
  Map<Declaration, MirFunction> bodies,
  Set<Declaration> entries,
) {
  final same = <Declaration, List<MirOp?>>{};
  for (final f in bodies.values) {
    for (final b in f.blocks) {
      if (!b.names) continue;
      for (final (_, op) in b.definitions) {
        if (op is! StaticCall) {
          if (op is FunctionOp) entries.addAll(op.named);
          continue;
        }
        final args = op.arguments;
        if (args.isEmpty) continue;
        final first = same[op.target];
        if (first == null) {
          if (!bodies.containsKey(op.target)) continue;
          same[op.target] = [
            for (final v in args)
              switch (f.operations[v]) {
                final IntLiteral i => i,
                final NullLiteral i => i,
                final ConstantReference i => i,
                _ => null,
              },
          ];
        } else {
          for (var i = 0; i < args.length; i++) {
            if (first[i] case final literal?
                when literal.form != f.operations[args[i]]?.form) {
              first[i] = null;
            }
          }
        }
      }
    }
  }
  return same;
}

/// Preserve the lanes of a call or its entry in their new positions.
CallSignature _taking(CallSignature s, List<int> keep) {
  if (s.references.isEmpty && s.doubles.isEmpty) return s;
  Set<int> move(Set<int> ids) => ids.isEmpty
      ? const {}
      : {
          for (final (j, i) in keep.indexed)
            if (ids.contains(i)) j,
        };
  return CallSignature(
    references: move(s.references),
    doubles: move(s.doubles),
    returnsReference: s.returnsReference,
    returnsDouble: s.returnsDouble,
    resultLanes: s.resultLanes,
    context: s.context,
    indirectResult: s.indirectResult,
    changes: s.changes,
  );
}

/// After a call has lost an argument, the paths which supplied it may
/// only have differed by how they converted it to a common representation.
MirFunction _trimJoins(MirFunction body, List<BasicBlock<MirOp>> calls) {
  final used = useCounts(calls, body.valueLimit);
  final live = _pruneScalars(calls, used);
  final keep = <BlockId, List<int>>{};
  for (final b in live.skip(1)) {
    if (b.parameters.any((p) => used[p.index] == 0)) {
      keep[b.id] = [
        for (final (i, p) in b.parameters.indexed)
          if (used[p.index] != 0) i,
      ];
    }
  }
  if (keep.isEmpty) return body.withBlocks(live);
  Edge send(Edge e) {
    final take = keep[e.block];
    return take == null
        ? e
        : Edge(e.block, [for (final i in take) e.arguments[i]]);
  }

  final blocks = [
    for (final b in live)
      b.changed(
        parameters: keep[b.id]?.map((i) => b.parameters[i]),
        end: b.end.mapEdges(send),
      ),
  ];
  final shorter = body.withBlocks(pruneScalars(blocks)).shortcutTransfers();
  return body.withBlocks(pruneScalars(_joinPaths(shorter).blocks));
}
