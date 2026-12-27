part of '../dartc_optimize.dart';

/// The cost up to which a body is tried with the literals of a call.
const _foldable = 30;

extension _FittedCalls on LeafInliner {
  /// The body to judge [call] by: what is left of the callee once the
  /// literals that the call passes are folded into it, if that takes no more
  /// room than the call, and else the callee itself.
  _Leaf? _fit(MirFunction caller, StaticCall call) {
    final leaf = _leaf(call.target);
    // A sole caller takes the body as it is, and a large body does not fold
    // to the size of a call.
    if (leaf == null ||
        leaf.parameter != null ||
        leaf.loops ||
        leaf.cost > _foldable ||
        _uses[call.target] == 1 ||
        _takesNoMore(leaf.body, call)) {
      return leaf;
    }
    final literals = [
      for (final argument in call.arguments)
        switch (caller.operations[argument]) {
          final IntLiteral literal => literal,
          final NullLiteral literal => literal,
          _ => null,
        },
    ];
    if (literals.every((l) => l == null)) return leaf;
    // Calls of one function mostly pass the same few literals.
    final given = literals
        .map(
          (l) => l is IntLiteral
              ? '${l.value}'
              : l == null
              ? ''
              : 'null',
        )
        .join(',');
    return (_fitted[leaf] ??= {})[given] ??= switch (_folded(
      leaf.body,
      literals,
    )) {
      final body when _takesNoMore(body, call) => _Leaf(body),
      _ => leaf,
    };
  }

  /// Whether [body] is straight code that takes no more room than [call].
  static bool _takesNoMore(MirFunction body, StaticCall call) =>
      switch (body.blocks) {
        [BasicBlock(:final definitions, end: Return())] =>
          _size(definitions) <= 2 + call.arguments.length,
        _ => false,
      };

  /// Whether [leaf] takes no more room than [call] in [block]. A call in it
  /// has to have its arguments in their places and all other values where it
  /// leaves them. That counts too unless [block] is one of [repeated], where the
  /// body saves time.
  bool _isNoLarger(
    _Leaf leaf,
    ValueId id,
    StaticCall call,
    BasicBlock<MirOp> block,
    Set<BlockId> Function() repeated,
  ) {
    final body = leaf.body.blocks.single.definitions;
    final room = (block.cold ? 1 : 2 + call.arguments.length) - _size(body);
    final calls = body.where((d) => d.$2 is StaticCall).length;
    if (room >= calls || room >= 0 && repeated().contains(block.id)) {
      return true;
    }
    // A branch takes the flags of a comparison directly. All the copies
    // together can spend the size of the one function that goes away.
    if (block.end case Branch(:final condition) when condition == id) {
      final result = leaf.body.blocks.single.end as Return;
      final copies = max(2, _uses[call.target] ?? 2);
      return !leaf.callsOthers &&
          leaf._room * (copies - 1) <= (leaf._callRoom + 1) * copies &&
          switch (leaf.body.operations[result.value]) {
            WordEquals() || IntLess() || IntBelow() || IsNull() => true,
            _ => false,
          };
    }
    return false;
  }

  /// [body] where each parameter that has one in [literals] is that literal.
  static MirFunction _folded(MirFunction body, List<MirOp?> literals) {
    var next = body.valueLimit;
    final values = <ValueId, ValueId>{}, made = <(ValueId, MirOp)>[];
    for (final (i, parameter) in body.parameters.indexed) {
      if (literals[i] case final literal?) {
        final value = values[parameter] = ValueId(next++);
        made.add((value, literal));
      }
    }
    final blocks = [
      for (final b in body.blocks) b.reading((v) => values[v] ?? v),
    ];
    blocks.first = blocks.first.changed(
      definitions: [...made, ...blocks.first.definitions],
    );
    return body.withBlocks(blocks).optimize();
  }
}
