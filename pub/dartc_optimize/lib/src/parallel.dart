part of '../dartc_optimize.dart';

/// Selects independent work after optimizing the bodies that will run.
/// Only known total calls are candidates. Costs determine the team size.
final class ParallelCalls({
  required final Declaration run,
  final Set<Declaration> reductions = const {},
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
    final plan = _Groups(this, body.valueLimit, work, body.parameters.toSet());
    final blocks = body.blocks.map(plan.block).toList();
    return plan.next == body.valueLimit ? body : body.withBlocks(blocks);
  }
}

typedef _Job = ({ValueId result, StaticCall call, ValueId? count, bool split});

/// A maximal group of independent calls in one basic block. The early
/// definitions produce arguments. Late ones transitively use a result.
final class _Group(final int start) {
  final jobs = <_Job>[];
  final dependent = <ValueId>{};
  var values = 5; // table, length, grain, zero and dispatch

  void add(ValueId id, StaticCall call, ValueId? count, bool split) {
    jobs.add((result: id, call: call, count: count, split: split));
    dependent.add(id);
    // Record, entry, action store, limit store and table store.
    values += 5 + (split ? 0 : call.arguments.length);
    if (count != null) values += 2;
  }
}

final class _Groups(
  final ParallelCalls calls,
  int first,
  final Map<Declaration, ScalarWork> work,
  final Set<ValueId> safe,
) {
  final _literals = <ValueId, int>{};
  int next = first;

  BasicBlock<MirOp> block(BasicBlock<MirOp> block) {
    final definitions = <(ValueId, MirOp)>[];
    _Group? pending;

    void flush() {
      final group = pending;
      pending = null;
      if (group == null ||
          group.jobs.length == 1 && !group.jobs.first.split ||
          next + group.values > calls.maxValues) {
        return;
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
      final bounds = op is StaticCall ? work[op.target] : null;
      final inputs = mirInputs(op);
      if ((_arithmetic(op) || op is ListLength || bounds != null) &&
          inputs.every(safe.contains)) {
        safe.add(id);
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
          final known = count == null ? bounds.iterations : _literals[count];
          if (known == null || known >= calls.minimumIterations) {
            (pending ??= _Group(definitions.length)).add(
              id,
              op,
              known == null ? count : null,
              calls.reductions.contains(op.target),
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
    final zero = group.jobs.every((j) => j.split) ? null : add(IntLiteral(0));
    var width = length;
    final reads = <(ValueId, MirOp)>[];
    for (final (i, job) in group.jobs.indexed) {
      final args = job.call.arguments;
      final record = add(NewCells(4 + (job.split ? 0 : args.length)));
      final entry = add(FunctionReference(calls.worker(job.call.target)));
      add(WriteCell(record, 0, entry));
      if (job.split) {
        add(WriteCell(record, 2, args.single));
      } else {
        add(WriteCell(record, 2, zero!));
        for (final (k, value) in args.indexed) {
          add(WriteCell(record, k + 4, value));
        }
      }
      add(WriteCell(table, i, record));
      if (job.count case final count?) {
        width = add(IntSubtract(width, add(IntLess(count, limit))));
      }
      reads.add((job.result, ReadCell(record, 1)));
    }
    add(StaticCall(calls.run, [table, length, width, limit]));
    definitions.addAll(reads);
  }
}
