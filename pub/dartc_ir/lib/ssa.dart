/// SSA control flow shared by Dart MIR and native LIR.
library;

/// A top-level function, by its library and name.
typedef Declaration = ({String library, String name});

/// Value numbers are local to one function. Each parameter and definition
/// defines one number. Edges supply the parameters of their destination.
final class FunctionBody<O>(
  final Declaration declaration,
  Iterable<BasicBlock<O>> blocks,
) {
  final List<BasicBlock<O>> blocks = .unmodifiable(blocks);

  /// The parameters of the function, which are those of its first block.
  List<int> get parameters => blocks.first.parameters;

  /// One more than the largest value number.
  late final int valueLimit = [
    for (final block in blocks) ...[
      ...block.parameters,
      for (final (value, _) in block.definitions) value,
    ],
  ].fold(0, (limit, value) => value < limit ? limit : value + 1);
}

final class BasicBlock<O>(
  final int id,
  Iterable<int> parameters,
  Iterable<(int, O)> definitions,
  final Transfer end,
) {
  final List<int> parameters = .unmodifiable(parameters);
  final List<(int, O)> definitions = .unmodifiable(definitions);
}

final class Edge(final int block, [Iterable<int> arguments = const []]) {
  final List<int> arguments = .unmodifiable(arguments);
}

sealed class Transfer() {
  /// The edges that leave the block.
  List<Edge> get edges => const [];
}

final class Return(final int value) extends Transfer;

final class Jump(final Edge edge) extends Transfer {
  @override
  List<Edge> get edges => [edge];
}

final class Branch(final int condition, final Edge yes, final Edge no)
    extends Transfer {
  @override
  List<Edge> get edges => [yes, no];
}

/// Rewrites the values and block destinations of a control transfer.
Transfer mapTransfer(
  Transfer end,
  int Function(int) value,
  int Function(int) block,
) {
  Edge edge(Edge e) => Edge(block(e.block), e.arguments.map(value));
  return switch (end) {
    Return(value: final id) => Return(value(id)),
    Jump(edge: final e) => Jump(edge(e)),
    Branch(:final condition, :final yes, :final no) => Branch(
      value(condition),
      edge(yes),
      edge(no),
    ),
  };
}
