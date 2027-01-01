part of '../dartc_optimize.dart';

/// The ends of blocks that throw, each kind of them once. A failed check only
/// calls the function that makes its object, records the trace and throws. That
/// call weighs little against the search for a handler, but a program has a
/// throw for every check. Without traces only the objects of [failures] are
/// known here.
final class _ThrowEnds(
  final Map<Declaration, Object> failures, {
  required final bool readsTraces,
}) {
  final shared = <Declaration, MirFunction>{};

  /// [body] with calls of [shared] for its throws.
  MirFunction share(MirFunction body) => body.withBlocks([
    for (final block in body.blocks)
      block.has(.call) ? _sharing(block) ?? block : block,
  ]);

  BasicBlock<MirOp>? _sharing(BasicBlock<MirOp> block) {
    final all = block.definitions, at = failureIn(block);
    if (at == null) return null;
    final (last, op) = all[at];
    if (op is! StaticCall || op.target != throwObject) return null;
    final object = op.arguments.single;
    var from = at;
    while (from > 0 && all[from - 1].$1 != object && _isTrace(all[from - 1])) {
      from--;
    }
    final made = from == 0 ? null : all[from - 1];
    final Declaration id;
    final List<ValueId> given;
    if (made case (final value, StaticCall(:final target))
        when value == object && failures.containsKey(target)) {
      from--;
      (id, given) = (
        Declaration(library: _library, name: 'throw ${target.name}'),
        const [],
      );
    } else {
      if (!readsTraces) return null;
      (id, given) = (
        Declaration(library: _library, name: 'throw object'),
        [object],
      );
    }
    final end = all.sublist(from, at + 1);
    final own = {...given, for (final (value, _) in end) value};
    if (!end.every((d) => d.$2.inputs.every(own.contains))) return null;
    final signature = given.isEmpty ? const CallSignature() : op.signature;
    // A trace leaves the shared function out, so its calls need no lines.
    shared[id] ??= MirFunction(id, [
      BasicBlock(BlockId(0), given, [
        for (final (value, inner) in end) (value, inner.atLine(null)),
      ], Return(last)),
    ], signature: signature);
    return block.changed(
      definitions: [
        ...all.take(from),
        (
          last,
          StaticCall(
            id,
            given,
            signature: signature,
            fails: true,
            line: op.line,
          ),
        ),
        ...all.skip(at + 1),
      ],
    );
  }

  late final _library = readsTraces ? tracedThrows : 'dartc:throws';

  static bool _isTrace((ValueId, MirOp) definition) => switch (definition.$2) {
    NullLiteral() => true,
    StaticCall(target: recordTrace || keepTrace) => true,
    _ => false,
  };
}
