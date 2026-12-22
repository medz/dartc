part of '../dartc_optimize.dart';

/// Selects independent work after optimizing the bodies that will run.
/// Only known total calls are candidates. Costs determine the team size.
final class ParallelCalls({
  required final Declaration run,
  final Map<Declaration, SumRange> reductions = const {},
  required final Declaration Function(Declaration) worker,
  required final int minimumIterations,
  required final int stackBytes,
  required final int maxValues,
}) {
  /// What some body names, so that it can run more than once.
  late final Set<Declaration> _named;

  /// [work] is the callee-first result of [scalarWork] on [bodies]. Once
  /// a function starts workers, neither it nor its callers can be workers.
  Map<Declaration, MirFunction> schedule(
    Map<Declaration, MirFunction> bodies,
    Map<Declaration, ScalarWork> work,
  ) {
    if (work.isEmpty) return bodies;
    _named = {for (final body in bodies.values) ...body.callees};
    final ready = <Declaration, ScalarWork>{};
    final scheduled = Map.of(bodies);
    for (final MapEntry(key: id, value: bounds) in work.entries) {
      final body = bodies[id]!;
      final next = _schedule(body, ready, bodies);
      scheduled[id] = next;
      if (identical(next, body) &&
          bounds.stackBytes <= stackBytes &&
          body.callees.every((d) => d == id || ready.containsKey(d))) {
        ready[id] = bounds;
      }
    }
    for (final id in bodies.keys) {
      if (!work.containsKey(id))
        scheduled[id] = _schedule(bodies[id]!, ready, bodies);
    }
    return scheduled;
  }

  MirFunction _schedule(
    MirFunction body,
    Map<Declaration, ScalarWork> work,
    Map<Declaration, MirFunction> bodies,
  ) {
    // A borrowed record makes the frame ineligible for tail calls. Preserve
    // transfers whose stack use would then no longer be bounded. Neither a
    // service nor an exit recurses through this frame, and nothing does if no
    // body names it.
    bool transfers(BasicBlock<MirOp> block) =>
        switch ((block.definitions.lastOrNull, block.end)) {
          ((final id, StaticCall(:final target)), Return(:final value)) =>
            id == value &&
                bodies.containsKey(target) &&
                !endings.contains(target) &&
                !work.containsKey(target),
          _ => false,
        };
    if (_named.contains(body.declaration) && body.blocks.any(transfers)) {
      return body;
    }
    final plan = _Groups(this, body.valueLimit, work);
    final blocks = body.blocks.map(plan.block).toList();
    return plan.next == body.valueLimit ? body : body.withBlocks(blocks);
  }
}

final class _Job(
  final ValueId result,
  final StaticCall call,
  final ValueId? count,
  final int? rangeIndex,
  final int? seedIndex,
) {
  late final arguments = rangeIndex == null
      ? call.arguments
      : [
          for (final (i, arg) in call.arguments.indexed)
            if (i != rangeIndex && i != seedIndex) arg,
        ];
  ValueId? get upper => rangeIndex == null ? null : call.arguments[rangeIndex!];

  /// Include an explicit initial accumulator once, after the join.
  ValueId? get seed => seedIndex == null ? null : call.arguments[seedIndex!];
}

/// A maximal group of independent calls in one basic block. The early
/// definitions produce arguments. Late ones transitively use a result.
final class _Group(final int start) {
  final jobs = <_Job>[];
  final dependent = <ValueId>{};
  var values = 5; // table, length, grain, zero and dispatch

  void add(_Job job) {
    jobs.add(job);
    dependent.add(job.result);
    // Record, entry, action store, limit store and table store.
    values += 5 + job.arguments.length;
    if (job.count != null) values += 2;
    if (job.seed != null) values++;
  }
}

final class _Groups(
  final ParallelCalls calls,
  int first,
  final Map<Declaration, ScalarWork> work,
) {
  final _literals = <ValueId, int>{};
  int next = first;

  BasicBlock<MirOp> block(BasicBlock<MirOp> block) {
    final definitions = <(ValueId, MirOp)>[];
    _Group? pending;
    // An effect ends the group, so a later one uses values that exist.

    void flush() {
      final group = pending;
      pending = null;
      if (group == null || next + group.values > calls.maxValues) return;
      if (group.jobs.singleOrNull case final job?) {
        final upper = job.upper;
        if (upper == null) return;
        final n = _literals[upper];
        if (n != null && n < 2 * calls.minimumIterations) return;
      }
      final late = <(ValueId, MirOp)>[];
      final results = group.jobs.map((j) => j.result).toSet();
      final original = definitions.sublist(group.start);
      definitions.length = group.start;
      for (final def in original) {
        if (results.contains(def.$1)) continue;
        (group.dependent.contains(def.$1) ? late : definitions).add(def);
      }
      _emit(group, definitions);
      definitions.addAll(late);
    }

    for (final (id, op) in block.definitions) {
      if (op is IntLiteral) _literals[id] = op.value;
      final bounds = op is StaticCall && !op.signature.returnsLanes
          ? work[op.target]
          : null;
      final inputs = op.inputs;
      if (op is ScalarOp || bounds != null) {
        if (pending case final group?
            when inputs.any(group.dependent.contains)) {
          if (op is StaticCall) {
            flush();
          } else {
            group.dependent.add(id);
          }
        }
        if (op is StaticCall && bounds != null) {
          final count = bounds.counter == null
              ? null
              : op.arguments[bounds.counter!];
          // An unconditional inner call can already pay for the whole job.
          final known =
              count == null || bounds.iterations >= calls.minimumIterations
              ? bounds.iterations
              : _literals[count];
          if (known == null || known >= calls.minimumIterations) {
            final range = calls.reductions[op.target];
            (pending ??= _Group(definitions.length)).add(
              _Job(
                id,
                op,
                known == null ? count : null,
                range == null ? null : bounds.counter,
                range?.seed,
              ),
            );
          }
        }
      } else {
        flush();
      }
      definitions.add((id, op));
    }
    flush();
    return BasicBlock(
      block.id,
      block.parameters,
      definitions,
      block.end,
      cold: block.cold,
    );
  }

  void _emit(_Group group, List<(ValueId, MirOp)> definitions) {
    ValueId add(MirOp op) {
      final id = ValueId(next++);
      definitions.add((id, op));
      return id;
    }

    final table = add(NewCells(group.jobs.length));
    final length = add(IntLiteral(group.jobs.length));
    final limit = add(IntLiteral(calls.minimumIterations));
    final zero = group.jobs.every((j) => j.upper != null)
        ? null
        : add(IntLiteral(0));
    var width = length;
    final reads = <(ValueId, MirOp)>[];
    for (final (i, job) in group.jobs.indexed) {
      final args = job.arguments;
      final record = add(NewCells(4 + args.length));
      final entry = add(FunctionReference(calls.worker(job.call.target)));
      add(WriteCell(record, 0, entry));
      add(WriteCell(record, 2, job.upper ?? zero!));
      for (final (k, value) in args.indexed) {
        add(WriteCell(record, k + 4, value));
      }
      add(WriteCell(table, i, record));
      if (job.count case final count?) {
        width = add(IntSubtract(width, add(IntLess(count, limit))));
      }
      final result = ReadCell(record, 1);
      if (job.seed case final seed?) {
        final partial = ValueId(next++);
        reads.add((partial, result));
        reads.add((job.result, IntAdd(seed, partial)));
      } else {
        reads.add((job.result, result));
      }
    }
    add(StaticCall(calls.run, [table, length, width, limit]));
    definitions.addAll(reads);
  }
}
