part of '../dartc_optimize.dart';

/// Where what a program throws can go.
///
/// [Throw](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L11747-L11790)
final class Throws(final Map<Declaration, MirFunction> _bodies) {
  /// The functions that a value can name.
  late final Set<Declaration> _named = {
    for (final body in _bodies.values)
      for (final block in body.blocks)
        for (final (_, op) in block.definitions)
          if (op
              case FunctionReference(:final target) || Activate(:final target))
            target,
  };

  /// The bodies that a throw can leave: those that reach [throwObject]
  /// without a handler in between. The set only grows, so the iteration ends.
  late final Set<Declaration> leaving = _leaving();

  Set<Declaration> _leaving() {
    final found = {throwObject};
    bool leaves(MirFunction body) => body.blocks.any(
      (b) => b.definitions.any(
        (d) => !b.catches(d.$1) && _entered(d.$2).any(found.contains),
      ),
    );
    for (var changed = true; changed;) {
      changed = false;
      for (final MapEntry(key: id, value: body) in _bodies.entries) {
        if (!found.contains(id) && leaves(body)) changed = found.add(id);
      }
    }
    return found;
  }

  /// The functions of this program that [op] runs. No exception crosses a
  /// frame of C.
  Iterable<Declaration> _entered(MirOp op) => switch (op) {
    StaticCall(:final target) => [target],
    Invoke() => _named,
    _ => const [],
  };

  bool _throws(MirOp op) => _entered(op).any(leaving.contains);

  /// The bodies that a call with a handler leads to.
  late final Set<Declaration> _guarded = _reachedFromHandlers();

  Set<Declaration> _reachedFromHandlers() {
    final found = <Declaration>{};
    final pending = [
      for (final body in _bodies.values)
        for (final block in body.blocks)
          if (block.end is Catch) ..._entered(block.definitions.last.$2),
    ];
    while (pending.isNotEmpty) {
      final id = pending.removeLast(), body = _bodies[id];
      if (body == null || !leaving.contains(id) || !found.add(id)) continue;
      for (final block in body.blocks) {
        for (final (_, op) in block.definitions) {
          pending.addAll(_entered(op));
        }
      }
    }
    return found;
  }

  /// Keeps a handler only at a call that can throw. No handler is around a
  /// body that no such call leads to. A throw that leaves it reports the
  /// value at once, since no code would run in between. The text for the
  /// object of a failed check is known from the function in [failures] that
  /// makes it, which gives a constant unless the program [readsTraces].
  Map<Declaration, MirFunction> settle(
    Map<Declaration, ({String text, String symbol})> failures, {
    required bool readsTraces,
  }) => {
    for (final MapEntry(key: id, value: body) in _bodies.entries)
      id: body.withBlocks(
        _reachable([
          for (final block in body.blocks)
            BasicBlock(
              block.id,
              block.parameters,
              [
                for (final (value, op)
                    in _guarded.contains(id)
                        ? _passOn(block.definitions)
                        : _report(block.definitions, failures))
                  (value, readsTraces ? op : _untraced(op, failures)),
              ],
              switch (block.end) {
                Catch(:final next) when !_throws(block.definitions.last.$2) =>
                  Jump(next),
                final end => end,
              },
              cold: block.cold,
            ),
        ]),
      ),
  };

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

  Iterable<(ValueId, MirOp)> _passOn(List<(ValueId, MirOp)> definitions) => [
    for (final (id, op) in definitions)
      (id, op is Uncaught ? IntLiteral(0) : op),
  ];

  Iterable<(ValueId, MirOp)> _report(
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
    return [
      for (final (id, op) in definitions)
        (
          id,
          switch (op) {
            Uncaught() => IntLiteral(1),
            StaticCall() when texts.containsKey(id) => StringLiteral(
              'Unhandled exception:\n${texts[id]}\n',
            ),
            StaticCall(target: throwObject, :final arguments) => StaticCall(
              texts.containsKey(arguments.single)
                  ? commandError
                  : uncaughtObject,
              arguments,
              signature: texts.containsKey(arguments.single)
                  ? const CallSignature()
                  : op.signature,
            ),
            _ => op,
          },
        ),
    ];
  }
}
