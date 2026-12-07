import 'lir.dart';
import 'ssa.dart';

/// Builds target helpers with the same SSA blocks as lowered Dart functions.
final class WordBuilder(final Declaration declaration) {
  final _blocks = <WordBlock>[];
  var _next = 0;

  WordBlock block([int arity = 0]) {
    final block = WordBlock._(this, _blocks.length, [
      for (var i = 0; i < arity; i++) _next++,
    ]);
    _blocks.add(block);
    return block;
  }

  LirFunction finish() => LirFunction(declaration, [
    for (final b in _blocks)
      BasicBlock(b.id, b.parameters, b._definitions, b.end),
  ]);
}

final class WordBlock._(
  final WordBuilder _builder,
  final int id,
  final List<int> parameters,
) {
  final _definitions = <(int, WordOp)>[];
  late Transfer end;

  int add(WordOp op) {
    final id = _builder._next++;
    _definitions.add((id, op));
    return id;
  }

  int number(int n) => add(ConstI64(n));
  int offset(int base, int bytes) => add(AddI64(base, number(bytes)));
  Edge edge([List<int> args = const []]) => Edge(id, args);
}
