part of '../dartc_optimize.dart';

/// Selects independent work after optimizing the bodies that will run.
/// Only known total calls are candidates. Costs determine the team size.
final class ParallelCalls({
  required final Declaration run,
  final Map<Declaration, SumRange> reductions = const {},
  required final Declaration Function(Declaration) worker,

  /// Names the group of independent calls with an index in a function.
  required final Declaration Function(Declaration caller, int index) batch,
  required final int minimumIterations,
  required final int stackBytes,
  required final int maxValues,

  /// The functions that do all of their work on the thread that calls them.
  final Set<Declaration> alone = const {},
}) {
  /// [work] is the callee-first result of [scalarWork] on [bodies]. Once
  /// a function starts workers, neither it nor its callers can be workers.
  Map<Declaration, MirFunction> schedule(
    Map<Declaration, MirFunction> bodies,
    Map<Declaration, ScalarWork> work,
  ) {
    if (work.isEmpty) return bodies;
    final ready = <Declaration, ScalarWork>{};
    final scheduled = Map.of(bodies);
    for (final MapEntry(key: id, value: bounds) in work.entries) {
      final body = bodies[id]!;
      final next = _schedule(body, ready, scheduled);
      scheduled[id] = next;
      if (!alone.contains(id) &&
          identical(next, body) &&
          bounds.stackBytes <= stackBytes &&
          body.callees.every((d) => d == id || ready.containsKey(d))) {
        ready[id] = bounds;
      }
    }
    for (final id in bodies.keys) {
      if (!work.containsKey(id)) {
        scheduled[id] = _schedule(bodies[id]!, ready, scheduled);
      }
    }
    return scheduled;
  }

  /// A group is a function of its own. Its records are gone when it returns,
  /// so the frame of [body] is still free for a tail call.
  MirFunction _schedule(
    MirFunction body,
    Map<Declaration, ScalarWork> work,
    Map<Declaration, MirFunction> scheduled,
  ) {
    if (alone.contains(body.declaration) ||
        !body.callees.any(work.containsKey)) {
      return body;
    }
    final plan = _Groups(this, body, work);
    final blocks = body.blocks.map(plan.block).toList();
    if (plan.batches.isEmpty) return body;
    for (final batch in plan.batches) {
      scheduled[batch.declaration] = batch;
    }
    final next = body.withBlocks(blocks);
    return plan.choices.isEmpty ? next : _moveBodies(next, plan.choices);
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
  final MirFunction body,
  final Map<Declaration, ScalarWork> work,
) {
  final _literals = <ValueId, int>{};
  final batches = <MirFunction>[];

  /// What takes the place of the calls with those results.
  final choices = <ValueId, MirFunction>{};
  late int next = body.valueLimit;
  late final _ranges = _Ranges(body);

  /// Whether the paths to [block] prove that [count] is too small to pay.
  bool _isShort(ValueId count, BlockId block) => _ranges._atMost(
    count,
    null,
    calls.minimumIterations - 1,
    _Point(block, .end),
  );

  BasicBlock<MirOp> block(BasicBlock<MirOp> block) {
    final definitions = <(ValueId, MirOp)>[];
    _Group? pending;
    // An effect ends the group, so a later one uses values that exist.

    void flush() {
      final group = pending;
      pending = null;
      if (group == null || group.values > calls.maxValues) return;
      if (group.jobs.singleOrNull case final job?) {
        if (!_splits(job)) return;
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
          final long = known == null
              ? !_isShort(count!, block.id)
              : known >= calls.minimumIterations;
          if (long) {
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
    return block.changed(definitions: definitions);
  }

  /// Calls a new function that runs the jobs of [group].
  void _emit(_Group group, List<(ValueId, MirOp)> definitions) {
    final batch = _batch(group), jobs = group.jobs;
    batches.add(batch.$1);
    final call = StaticCall(
      batch.$1.declaration,
      batch.$2,
      signature: batch.$1.signature,
    );
    final results = jobs.length == 1 ? jobs.single.result : ValueId(next++);
    definitions.add((results, call));
    if (_choice(group, call) case final choice?) choices[results] = choice;
    if (jobs.length == 1) return;
    for (final (i, job) in jobs.indexed) {
      definitions.add((job.result, ProjectRecord(results, i)));
    }
  }

  /// Whether [job] is a range that may have enough work for two threads.
  bool _splits(_Job job) {
    if (job.upper case final upper?) {
      final n = _literals[upper];
      return n == null || n >= 2 * calls.minimumIterations;
    }
    return false;
  }

  /// Makes the calls of [group] here while their counts are small, which costs
  /// a comparison, and else [batch]. That tells how many threads there is work
  /// for. Null if there always is enough for two.
  MirFunction? _choice(_Group group, StaticCall batch) {
    final jobs = group.jobs, least = calls.minimumIterations;
    final counts = <ValueId>{};
    var threads = 0;
    for (final job in jobs) {
      if (job.count case final count?) {
        counts.add(count);
      } else {
        threads += _splits(job) ? 2 : 1;
      }
    }
    if (counts.isEmpty || threads > 1) return null;
    final arguments = batch.arguments;
    final parameters = List.generate(arguments.length, ValueId.new);
    ValueId given(ValueId value) => parameters[arguments.indexOf(value)];

    final entry = _Code(parameters.length);
    final below = entry.add(
      IntLiteral((jobs.length == 1 ? 2 * least : least) - 1),
    );
    ValueId? long;
    for (final count in counts) {
      final more = entry.add(IntLess(below, given(count)));
      long = long == null ? more : entry.add(IntOr(long, more));
    }
    final shared = _Code(entry.next);
    final both = shared.add(batch.withInputs(given));
    final here = _Code(shared.next);
    ValueId use(ValueId value) => switch (_literals[value]) {
      final n? => here.add(IntLiteral(n)),
      null => given(value),
    };
    final result = here.record([
      for (final job in jobs) here.add(job.call.withInputs(use)),
    ]);
    return MirFunction(batch.target, [
      BasicBlock(
        const BlockId(0),
        parameters,
        entry.definitions,
        Branch(long!, Edge(const BlockId(1)), Edge(const BlockId(2))),
      ),
      BasicBlock(
        const BlockId(1),
        const [],
        shared.definitions,
        Return(both),
        cold: true,
      ),
      BasicBlock(const BlockId(2), const [], here.definitions, Return(result)),
    ], signature: batch.signature);
  }

  /// The function and the values that it takes. Known words are its own.
  (MirFunction, List<ValueId>) _batch(_Group group) {
    final code = _Code(0), add = code.add;
    final taken = <ValueId, ValueId>{}, literals = <int, ValueId>{};
    ValueId literal(int n) => literals[n] ??= add(IntLiteral(n));
    ValueId use(ValueId value) => switch (_literals[value]) {
      final n? => literal(n),
      null => taken[value] ??= ValueId(code.next++),
    };

    final table = add(NewCells(group.jobs.length));
    final length = literal(group.jobs.length);
    final limit = literal(calls.minimumIterations);
    var width = length;
    final records = <ValueId>[];
    for (final (i, job) in group.jobs.indexed) {
      final args = job.arguments;
      final record = add(NewCells(4 + args.length));
      final entry = add(FunctionReference(calls.worker(job.call.target)));
      add(WriteCell(record, 0, entry));
      final upper = job.upper;
      add(WriteCell(record, 2, upper == null ? literal(0) : use(upper)));
      for (final (k, value) in args.indexed) {
        add(WriteCell(record, k + 4, use(value)));
      }
      add(WriteCell(table, i, record));
      if (job.count case final count?) {
        width = add(IntSubtract(width, add(IntLess(use(count), limit))));
      }
      records.add(record);
    }
    add(StaticCall(calls.run, [table, length, width, limit]));
    final results = <ValueId>[];
    for (final (i, job) in group.jobs.indexed) {
      final value = add(ReadCell(records[i], 1));
      results.add(switch (job.seed) {
        final seed? => add(IntAdd(use(seed), value)),
        null => value,
      });
    }
    final result = code.record(results);
    final batch = MirFunction(
      calls.batch(body.declaration, batches.length),
      [BasicBlock(BlockId(0), taken.values, code.definitions, Return(result))],
      signature: CallSignature(
        resultLanes: results.length == 1
            ? const []
            : .filled(results.length, .word),
      ),
    );
    return (batch, [...taken.keys]);
  }
}

/// The operations of a block, whose values have the numbers from [next].
final class _Code(var int next) {
  final definitions = <(ValueId, MirOp)>[];

  ValueId add(MirOp op) {
    final id = ValueId(next++);
    definitions.add((id, op));
    return id;
  }

  /// A record of [values], or the only one.
  ValueId record(List<ValueId> values) =>
      values.length == 1 ? values.single : add(ConstructRecord(values));
}
