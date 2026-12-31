/// Builds functions in LIR by hand.
library;

import 'lir.dart';
import 'ssa.dart';

/// Builds target helpers with the same SSA blocks as lowered Dart functions.
final class WordBuilder(final Declaration declaration) {
  final _blocks = <WordBlock>[];
  var _next = 0;

  WordBlock block([int arity = 0]) {
    final block = WordBlock._(this, BlockId(_blocks.length), [
      for (var i = 0; i < arity; i++) ValueId(_next++),
    ]);
    _blocks.add(block);
    return block;
  }

  LirFunction finish({CallSignature signature = const CallSignature()}) =>
      LirFunction(declaration, [
        for (final b in _blocks)
          BasicBlock(b.id, b.parameters, b._definitions, b.end, cold: b.cold),
      ], signature: signature);
}

final class WordBlock._(
  final WordBuilder _builder,
  final BlockId id,
  final List<ValueId> parameters,
) {
  final _definitions = <(ValueId, WordOp)>[];
  var cold = false;
  late Transfer end;

  ValueId add(WordOp op) {
    final id = ValueId(_builder._next++);
    _definitions.add((id, op));
    return id;
  }

  ValueId number(int n) => add(ConstI64(n));
  ValueId offset(ValueId base, int bytes) => add(AddI64(base, number(bytes)));

  // Every jump to this block without arguments describes the same edge.
  final Edge _plain = Edge(id);
  Edge edge([List<ValueId>? args]) => args == null ? _plain : Edge(id, args);
}
