part of '../dartc_optimize.dart';

/// Where what a program throws can go.
///
/// [Throw](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L11749-L11792)
final class Throws(final Map<Declaration, MirFunction> _bodies) {
  /// The functions of each table, and for null those that a value can name.
  final _named = <Declaration?, Set<Declaration>>{null: {}};

  /// The table that a call selects its function from.
  final _tables = Map<MirOp, Declaration>.identity();

  this {
    for (final MapEntry(key: id, value: body) in _bodies.entries) {
      if (TableOp.of(body) case FunctionTable(:final targets)) {
        _named[id] = targets.toSet();
      }
    }
    _bodies.values
        .where((b) => !_named.containsKey(b.declaration))
        .forEach(_readValues);
  }

  void _readValues(MirFunction body) {
    final any = _named[null]!, selected = <ValueId, Declaration>{};
    for (final block in body.blocks) {
      if (!block.names) continue;
      for (final (id, op) in block.definitions) {
        if (op is SelectedFunction) {
          selected[id] = op.table;
        } else if (op case FunctionOp(:final named)) {
          any.addAll(named);
        }
      }
    }
    if (selected.isEmpty) return;
    void pass(ValueId value) {
      if (selected[value] case final table?) any.addAll(_named[table]!);
    }

    for (final block in body.blocks) {
      for (final (_, op) in block.definitions) {
        if (op case Invoke(:final function, :final arguments)
            when selected.containsKey(function)) {
          _tables[op] = selected[function]!;
          for (final v in arguments) {
            pass(v);
          }
        } else {
          for (final input in op.inputs) {
            pass(input);
          }
        }
      }
      for (final input in block.end.inputs) {
        pass(input);
      }
    }
  }

  /// The bodies that a throw can leave: those that reach [throwObject]
  /// without a handler in between.
  late final Set<Declaration> leaving = _leaving();

  Set<Declaration> _leaving() {
    final callers = <Declaration, Set<Declaration>>{};
    final invokers = <Declaration?, Set<Declaration>>{};
    for (final MapEntry(key: id, value: body) in _bodies.entries) {
      for (final block in body.blocks) {
        if (!_runs(block)) continue;
        for (final (value, op) in block.definitions) {
          if (block.catches(value)) continue;
          if (op case StaticCall(:final target)) {
            (callers[target] ??= {}).add(id);
          } else if (op is Invoke) {
            (invokers[_tables[op]] ??= {}).add(id);
          }
        }
      }
    }
    final found = {throwObject}, pending = [throwObject];
    void leaves(Declaration id) {
      if (found.add(id)) pending.add(id);
    }

    // The tables have far more names than there are chains of calls through
    // them, so each waits until the direct calls are followed.
    while (pending.isNotEmpty) {
      while (pending.isNotEmpty) {
        callers[pending.removeLast()]?.forEach(leaves);
      }
      invokers.removeWhere((table, callers) {
        if (!_named[table]!.any(found.contains)) return false;
        callers.forEach(leaves);
        return true;
      });
    }
    return found;
  }

  static bool _runs(BasicBlock<MirOp> block) =>
      block.has(.call) || block.has(.invocation);

  /// Whether an exception can leave what [op] runs. None crosses a frame of C.
  bool _throws(MirOp op) => switch (op) {
    StaticCall(:final target) => leaving.contains(target),
    Invoke() => _named[_tables[op]]!.any(leaving.contains),
    _ => false,
  };

  /// The bodies that a call with a handler leads to.
  late final Set<Declaration> _guarded = _reachedFromHandlers();

  Set<Declaration> _reachedFromHandlers() {
    final found = <Declaration>{}, pending = <Declaration>[];
    final ran = <Declaration?>{};
    void lead(Declaration id) {
      if (leaving.contains(id) && found.add(id)) pending.add(id);
    }

    void enter(MirOp op) {
      if (op case StaticCall(:final target)) {
        lead(target);
      } else if (op is Invoke && ran.add(_tables[op])) {
        _named[_tables[op]]!.forEach(lead);
      }
    }

    for (final body in _bodies.values) {
      for (final block in body.blocks) {
        if (block.end is Catch) enter(block.definitions.last.$2);
      }
    }
    while (pending.isNotEmpty) {
      final body = _bodies[pending.removeLast()];
      for (final block in body?.blocks ?? const <BasicBlock<MirOp>>[]) {
        if (!_runs(block)) continue;
        for (final (_, op) in block.definitions) {
          enter(op);
        }
      }
    }
    return found;
  }

  /// Keeps a handler only at a call that can throw. No handler is around a
  /// body that no such call leads to. A throw that leaves it reports the
  /// value at once, since no code would run in between. The text for the
  /// object of a failed check is known from the function in [failures] that
  /// makes it, which gives a constant unless the program [readsTraces]. Throws
  /// that are alike share one function, which the result has too. Any report of
  /// a program that [tracesErrors] asks for its object.
  Map<Declaration, MirFunction> settle(
    Map<Declaration, ({String text, String symbol})> failures, {
    required bool readsTraces,
    bool tracesErrors = false,
  }) {
    final ends = _ThrowEnds(failures, readsTraces: readsTraces);
    MirFunction settled(
      MirFunction body,
      MirOp Function(ValueId, MirOp) Function(List<(ValueId, MirOp)>) change,
    ) {
      final next = body.withBlocks([
        for (final block in body.blocks)
          if (block.has(.call) || block.has(.uncaught) || block.end is Catch)
            _settled(
              block,
              change(block.definitions),
              readsTraces ? null : failures,
            )
          else
            block,
      ]);
      return identical(next, body)
          ? body
          : next.withBlocks(_reachable(next.blocks));
    }

    return {
      for (final MapEntry(key: id, value: body) in _bodies.entries)
        id: _guarded.contains(id)
            ? settled(ends.share(body), (_) => _passOn)
            : settled(
                body,
                (all) => _report(all, tracesErrors ? const {} : failures),
              ),
      for (final MapEntry(key: id, value: body) in ends.shared.entries)
        id: settled(body, (_) => _passOn),
    };
  }

  /// [block] with what [change] gives for each operation. The [failures] are
  /// null if the program reads traces.
  BasicBlock<MirOp> _settled(
    BasicBlock<MirOp> block,
    MirOp Function(ValueId, MirOp) change,
    Map<Declaration, ({String text, String symbol})>? failures,
  ) {
    final next = block.replacing((id, op) {
      final changed = change(id, op);
      return failures == null ? changed : _untraced(changed, failures);
    });
    return switch (block.end) {
      Catch(next: final edge) when !_throws(block.definitions.last.$2) =>
        next.changed(end: Jump(edge)),
      _ => next,
    };
  }

  MirOp _passOn(ValueId _, MirOp op) => op is Uncaught ? IntLiteral(0) : op;

  MirOp Function(ValueId, MirOp) _report(
    List<(ValueId, MirOp)> definitions,
    Map<Declaration, ({String text, String symbol})> failures,
  ) {
    final thrown = {
      for (final (_, op) in definitions)
        if (op case StaticCall(target: throwObject, :final arguments))
          arguments.single,
    };
    final texts = {
      for (final (id, op) in definitions)
        if (op case StaticCall(:final target) when thrown.contains(id))
          id: ?failures[target]?.text,
    };
    return (id, op) => switch (op) {
      Uncaught() => IntLiteral(1),
      StaticCall() when texts.containsKey(id) => StringLiteral(
        'Unhandled exception:\n${texts[id]}\n',
      ),
      StaticCall(target: throwObject, :final arguments, :final line) =>
        StaticCall(
          texts.containsKey(arguments.single) ? commandError : uncaughtObject,
          arguments,
          signature: texts.containsKey(arguments.single)
              ? const CallSignature()
              : op.signature,
          line: line,
        ),
      _ => op,
    };
  }
}

/// [op] where nothing reads a trace.
MirOp _untraced(
  MirOp op,
  Map<Declaration, ({String text, String symbol})> failures,
) => switch (op) {
  StaticCall(:final target) when traceServices.contains(target) =>
    NullLiteral(),
  StaticCall(:final target) when failures.containsKey(target) =>
    ConstantReference(failures[target]!.symbol),
  _ => op,
};

/// [body] as if each function that it calls can throw and a handler can be
/// around it. One of the runtime, which none
/// [hasBody] of, does not throw.
MirFunction settleThrowsApart(
  MirFunction body,
  Map<Declaration, ({String text, String symbol})> failures, {
  required bool Function(Declaration) hasBody,
  required bool readsTraces,
}) {
  final next = body.withBlocks([
    for (final block in body.blocks)
      if (block.has(.call) || block.has(.uncaught) || block.end is Catch)
        _settledApart(block, hasBody, readsTraces ? null : failures)
      else
        block,
  ]);
  return identical(next, body)
      ? body
      : next.withBlocks(_reachable(next.blocks));
}

/// [block] of a function that is settled apart. The [failures] are null if the
/// program reads traces.
BasicBlock<MirOp> _settledApart(
  BasicBlock<MirOp> block,
  bool Function(Declaration) hasBody,
  Map<Declaration, ({String text, String symbol})>? failures,
) {
  final next = block.replacing(
    (_, op) => op is Uncaught
        ? IntLiteral(0)
        : failures == null
        ? op
        : _untraced(op, failures),
  );
  return switch (next.end) {
    Catch(next: final edge)
        when switch (next.definitions.last.$2) {
          StaticCall(:final target) =>
            target != throwObject &&
                (!hasBody(target) ||
                    // Writing a number can be a part of what is around it.
                    target == integerString ||
                    target == floatingString),
          Invoke() => false,
          _ => true,
        } =>
      next.changed(end: Jump(edge)),
    _ => next,
  };
}
