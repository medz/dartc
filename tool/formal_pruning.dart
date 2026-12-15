part of 'formal.dart';

/// Opaque operations have distinct identities shared by the two bodies.
/// Give Lean the operands even of calls, storage and writes.
final class _Pruned(final MirFunction body) {
  final _tags = Map<MirOp, int>.identity();

  String _encode(MirOp op) => switch (op) {
    IntLiteral() || IntLess() || WordEquals() => _parallelOp(op),
    StaticCall(:final target) when target == body.declaration =>
      '(.call ${_values(mirInputs(op))})',
    _ =>
      '(.other ${_tags.putIfAbsent(op, () => _tags.length + 5)} ${_values(mirInputs(op))})',
  };

  String show(MirFunction f) => _leanBlocks(f, _encode);

  void check(StringBuffer out, {required bool faults}) {
    final kept = body.withBlocks(pruneUnusedTests(body.blocks));
    verifyMir(kept, .functionOptimization, const {});
    final count =
        body.blocks.fold<int>(0, (n, b) => n + b.definitions.length) -
        kept.blocks.fold<int>(0, (n, b) => n + b.definitions.length);
    _rewrote(count, 'pruneUnusedTests');
    final source = show(body);
    void expect(MirFunction target, bool ok) => out.writeln(
      'example : pruning.check $source ${show(target)} = $ok := by decide +kernel',
    );
    expect(kept, true);
    if (!faults) return;
    final defs = kept.blocks.expand((b) => b.definitions);
    for (final omit in [
      defs.firstWhere((d) => d.$2 is IntLiteral),
      defs.firstWhere((d) => d.$2 is StaticCall),
    ]) {
      expect(
        kept.withBlocks([
          for (final b in kept.blocks)
            BasicBlock(
              b.id,
              b.parameters,
              b.definitions.where((d) => d != omit),
              b.end,
            ),
        ]),
        false,
      );
    }
  }
}

/// Follow the callback's first argument through the loop to its producer.
void _emptyContext(
  StringBuffer out,
  MirFunction entry,
  MirFunction caller,
  MirFunction callback,
  ValueId context,
) {
  final defs = entry.blocks.expand((b) => b.definitions);
  final call = defs
      .map((d) => d.$2)
      .whereType<StaticCall>()
      .singleWhere((op) => op.target == caller.declaration);
  final actual = call.arguments[caller.parameters.indexOf(context)];
  final producer = defs.singleWhere((d) => d.$1 == actual).$2;
  final encoding = _Pruned(callback);
  void expect(MirOp op, MirFunction target, bool valid) => out.writeln(
    'example : pruning.empty ${encoding._encode(op)} ${encoding.show(target)} = $valid := by decide +kernel',
  );
  expect(producer, callback, true);
  expect(IntLiteral(1), callback, false);
  final b = callback.blocks.single;
  expect(
    producer,
    callback.withBlocks([
      BasicBlock(b.id, b.parameters, b.definitions, Return(b.parameters.first)),
    ]),
    false,
  );
}
