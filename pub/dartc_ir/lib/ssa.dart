/// SSA control flow shared by Dart MIR and native LIR.
library;

/// A top-level function, by its library and name.
typedef Declaration = ({String library, String name});

/// Identifies a definition or parameter within a function.
extension type const ValueId(int index) {}

/// Identifies a control-flow destination within a function.
extension type const BlockId(int index) {}

/// The unboxed doubles, integer record widths and object references at a
/// Dart call boundary.
final class const CallSignature({
  final Set<int> doubles = const {},
  final bool returnsDouble = false,
  final Map<int, int> recordParameters = const {},
  final int recordResult = 0,
  final Set<int> references = const {},
  final bool returnsReference = false,
}) {
  bool get carriesRecords => recordResult != 0 || recordParameters.isNotEmpty;
}

/// Value numbers are local to one function. Each parameter and definition
/// defines one number. Edges supply the parameters of their destination.
final class FunctionBody<O>(
  final Declaration declaration,
  Iterable<BasicBlock<O>> blocks, {
  final CallSignature signature = const CallSignature(),
}) {
  final List<BasicBlock<O>> blocks = .unmodifiable(blocks);

  FunctionBody<O> withBlocks(Iterable<BasicBlock<O>> blocks) =>
      FunctionBody(declaration, blocks, signature: signature);

  /// The parameters of the function, which are those of its first block.
  List<ValueId> get parameters => blocks.first.parameters;

  /// Fresh indices in definition order. A rewrite can replace entries
  /// without affecting the body or a concurrent analysis.
  Map<BlockId, BasicBlock<O>> indexBlocks() => {
    for (final b in blocks) b.id: b,
  };

  Map<ValueId, O> indexDefinitions() => {
    for (final b in blocks)
      for (final (id, op) in b.definitions) id: op,
  };

  /// First block number available to a transformation.
  int get blockLimit {
    var limit = 0;
    for (final b in blocks) {
      if (b.id.index >= limit) limit = b.id.index + 1;
    }
    return limit;
  }

  /// One more than the largest value number. Avoid a list of all IDs.
  late final int valueLimit = _valueLimit();

  int _valueLimit() {
    var limit = 0;
    for (final b in blocks) {
      for (final v in b.parameters) {
        if (v.index >= limit) limit = v.index + 1;
      }
      for (final (v, _) in b.definitions) {
        if (v.index >= limit) limit = v.index + 1;
      }
    }
    return limit;
  }
}

/// A [cold] block is rarely run: it keeps its place for analyses, and code
/// for it comes after the rest of the function.
final class BasicBlock<O>(
  final BlockId id,
  Iterable<ValueId> parameters,
  Iterable<(ValueId, O)> definitions,
  final Transfer end, {
  final bool cold = false,
}) {
  final List<ValueId> parameters = .unmodifiable(parameters);
  final List<(ValueId, O)> definitions = .unmodifiable(definitions);
}

final class Edge(
  final BlockId block, [
  Iterable<ValueId> arguments = const [],
]) {
  final List<ValueId> arguments = .unmodifiable(arguments);
}

sealed class Transfer() {
  /// Every value read by the terminator, including outgoing arguments.
  List<ValueId> get inputs => switch (this) {
    Return(:final value) => [value],
    Jump(:final edge) => edge.arguments,
    Branch(:final condition, :final yes, :final no) => [
      condition,
      ...yes.arguments,
      ...no.arguments,
    ],
  };

  /// The edges that leave the block.
  List<Edge> get edges => const [];
}

final class Return(final ValueId value) extends Transfer;

final class Jump(final Edge edge) extends Transfer {
  @override
  List<Edge> get edges => [edge];
}

final class Branch(final ValueId condition, final Edge yes, final Edge no)
    extends Transfer {
  @override
  List<Edge> get edges => [yes, no];
}

/// Rewrites the values and block destinations of a control transfer.
Transfer mapTransfer(
  Transfer end,
  ValueId Function(ValueId) value,
  BlockId Function(BlockId) block,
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
