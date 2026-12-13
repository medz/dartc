part of '../dartc_optimize.dart';

/// Selects independent work after optimizing the bodies that will run.
/// The two cost tests never establish safety. Either may veto a safe pair.
final class ParallelCalls({
  required final Declaration start,
  required final Declaration finish,
  required final Declaration Function(Declaration) worker,
  required final int minimumIterations,
  required final int stackBytes,
  required final int maxValues,
}) {
  /// [work] is the callee-first result of [scalarWork] on [bodies]. Once
  /// a function starts workers, neither it nor its callers can be workers.
  List<MirFunction> schedule(
    List<MirFunction> bodies,
    Map<Declaration, ScalarWork> work,
  ) {
    final byId = {for (final body in bodies) body.declaration: body};
    final ready = <Declaration, ScalarWork>{};
    final scheduled = <Declaration, MirFunction>{};
    for (final MapEntry(key: id, value: bounds) in work.entries) {
      final body = byId[id]!;
      final next = _schedule(body, ready);
      scheduled[id] = next;
      if (identical(next, body) &&
          bounds.stackBytes <= stackBytes &&
          body.callees.every((d) => d == id || ready.containsKey(d))) {
        ready[id] = bounds;
      }
    }
    return [
      for (final body in bodies)
        scheduled[body.declaration] ?? _schedule(body, ready),
    ];
  }

  MirFunction _schedule(MirFunction body, Map<Declaration, ScalarWork> work) {
    // A borrowed record makes the frame ineligible for tail calls. Preserve
    // transfers whose stack use would then no longer be bounded.
    for (final block in body.blocks) {
      if ((block.definitions.lastOrNull, block.end)
          case ((final id, StaticCall(:final target)), Return(:final value))
          when id == value && !work.containsKey(target)) {
        return body;
      }
    }
    final plan = _Pairs(this, body.valueLimit, work, body.parameters.toSet());
    final blocks = body.blocks.map(plan.block).toList();
    return plan.next == body.valueLimit ? body : body.withBlocks(blocks);
  }
}

/// Values that must wait for the first result, in a single block.
final class _Candidate(final int index, final ValueId? count, ValueId result) {
  final dependent = {result};
}

final class _Pairs(
  final ParallelCalls calls,
  int first,
  final Map<Declaration, ScalarWork> work,
  final Set<ValueId> safe,
) {
  final _literals = <ValueId, int>{};
  int next = first;

  BasicBlock<MirOp> block(BasicBlock<MirOp> block) {
    final definitions = <(ValueId, MirOp)>[];
    _Candidate? pending;
    for (final (id, op) in block.definitions) {
      if (op is IntLiteral) _literals[id] = op.value;
      final bounds = op is StaticCall ? work[op.target] : null;
      final inputs = mirInputs(op);
      if ((_arithmetic(op) || op is ListLength || bounds != null) &&
          inputs.every(safe.contains)) {
        safe.add(id);
        if (pending != null && inputs.any(pending.dependent.contains)) {
          if (op is StaticCall) {
            pending = null;
          } else {
            pending.dependent.add(id);
          }
        }
        if (op is StaticCall && bounds != null) {
          final count = bounds.counter == null
              ? null
              : op.arguments[bounds.counter!];
          final known = count == null ? bounds.iterations : _literals[count];
          if (known == null || known >= calls.minimumIterations) {
            final check = known == null ? count : null;
            if (pending != null) {
              if (_pair(definitions, pending, (id, op), check)) {
                pending = null;
                continue;
              }
            }
            pending = _Candidate(definitions.length, check, id);
          }
        }
      } else {
        pending = null;
      }
      definitions.add((id, op));
    }
    return BasicBlock(
      block.id,
      block.parameters,
      definitions,
      block.end,
      cold: block.cold,
    );
  }

  /// Evaluate independent arguments before launch and defer users of the
  /// first result until after the join. Keep both groups in source order.
  bool _pair(
    List<(ValueId, MirOp)> definitions,
    _Candidate first,
    (ValueId, StaticCall) second,
    ValueId? count,
  ) {
    final (result, operation) = definitions[first.index];
    final call = operation as StaticCall;
    final arguments = call.arguments;
    final checks = <ValueId>{?first.count, ?count};
    // The record, stores, entry, cost test and launch all need fresh names.
    if (next + arguments.length + 4 + 2 * checks.length > calls.maxValues) {
      return false;
    }
    final between = definitions.sublist(first.index + 1);
    definitions.length = first.index;
    final after = <(ValueId, MirOp)>[];
    for (final def in between) {
      (first.dependent.contains(def.$1) ? after : definitions).add(def);
    }
    ValueId add(MirOp op) {
      final id = ValueId(next++);
      definitions.add((id, op));
      return id;
    }

    final record = add(NewCells(arguments.isEmpty ? 2 : arguments.length + 1));
    for (final (i, value) in arguments.indexed) {
      add(WriteCell(record, i + 1, value));
    }
    final entry = add(FunctionReference(calls.worker(call.target)));
    final short = switch (checks.length) {
      0 => add(IntLiteral(0)),
      _ => () {
        final limit = add(IntLiteral(calls.minimumIterations));
        final tests = [for (final n in checks) add(IntLess(n, limit))];
        return tests.length == 1
            ? tests.first
            : add(IntAdd(tests.first, tests.last));
      }(),
    };
    final status = add(StaticCall(calls.start, [record, entry, short]));
    definitions.add(second);
    definitions.add((result, StaticCall(calls.finish, [record, status])));
    definitions.addAll(after);
    return true;
  }
}
