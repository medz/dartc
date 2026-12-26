part of '../ssa.dart';

final class Edge(
  final BlockId block, [
  Iterable<ValueId> arguments = const [],
]) {
  final List<ValueId> arguments = arguments.isEmpty
      ? const <ValueId>[]
      : .unmodifiableOf(arguments);
}

sealed class Transfer() {
  /// Every value read by the terminator, including outgoing arguments.
  List<ValueId> get inputs => switch (this) {
    Return(:final value, rest: []) => [value],
    Return(:final value, :final rest) => [value, ...rest],
    Jump(:final edge) => edge.arguments,
    Branch(
      :final condition,
      yes: Edge(arguments: []),
      no: Edge(arguments: []),
    ) =>
      [condition],
    Branch(:final condition, :final yes, :final no) => [
      condition,
      ...yes.arguments,
      ...no.arguments,
    ],
    Catch(:final next, handler: Edge(arguments: [])) => next.arguments,
    Catch(:final next, :final handler) => [
      ...next.arguments,
      ...handler.arguments,
    ],
    Stop() || Unreachable() => const [],
  };

  /// The edges that leave the block.
  List<Edge> get edges => const [];

  Transfer mapEdges(Edge Function(Edge) map) => switch (this) {
    Return() || Stop() || Unreachable() => this,
    Jump(:final edge) => Jump(map(edge)),
    Branch(:final condition, :final yes, :final no) => Branch(
      condition,
      map(yes),
      map(no),
    ),
    Catch(:final call, :final next, :final handler) => Catch(
      call,
      map(next),
      map(handler),
    ),
  };
}

/// A native aggregate can return several independent words in parallel.
final class Return(final ValueId value, [final List<ValueId> rest = const []])
    extends Transfer;

final class Jump(final Edge edge) extends Transfer {
  @override
  late final List<Edge> edges = [edge];
}

final class Branch(final ValueId condition, final Edge yes, final Edge no)
    extends Transfer {
  @override
  late final List<Edge> edges = [yes, no];
}

/// Ends a block after [call], its last definition. When that throws, control
/// goes to [handler], where the call has no value. No other edge enters
/// either destination, so each can hold what only its own path needs.
final class Catch(final ValueId call, final Edge next, final Edge handler)
    extends Transfer {
  @override
  late final List<Edge> edges = [next, handler];
}

/// Ends a block at [call], its last definition, which never returns.
final class Stop(final ValueId call, {final StopFrame frame = .any})
    extends Transfer;

/// Ends a block that control never comes to the end of. The program stops there
/// if it does all the same.
final class Unreachable() extends Transfer;

/// What [use] gives for each of [values], or the list itself if nothing
/// changes. It asks for each once, in order.
List<ValueId> mapValues(List<ValueId> values, ValueId Function(ValueId) use) {
  List<ValueId>? mapped;
  for (var i = 0; i < values.length; i++) {
    final own = values[i], next = use(own);
    if (mapped != null) {
      mapped.add(next);
    } else if (next != own) {
      mapped = values.sublist(0, i)..add(next);
    }
  }
  return mapped ?? values;
}

/// Rewrites the values and block destinations of a control transfer. What
/// stays the same is not copied.
Transfer mapTransfer(
  Transfer end,
  ValueId Function(ValueId) value, [
  BlockId Function(BlockId)? block,
]) {
  Edge edge(Edge e) {
    final arguments = mapValues(e.arguments, value);
    final to = block?.call(e.block) ?? e.block;
    return to == e.block && identical(arguments, e.arguments)
        ? e
        : Edge(to, arguments);
  }

  switch (end) {
    case Return(value: final id, :final rest):
      final result = value(id), more = mapValues(rest, value);
      return result == id && identical(more, rest) ? end : Return(result, more);
    case Jump(edge: final e):
      final next = edge(e);
      return identical(next, e) ? end : Jump(next);
    case Branch(:final condition, :final yes, :final no):
      final test = value(condition), a = edge(yes), b = edge(no);
      return test == condition && identical(a, yes) && identical(b, no)
          ? end
          : Branch(test, a, b);
    case Catch(:final call, :final next, :final handler):
      final source = value(call), a = edge(next), b = edge(handler);
      return source == call && identical(a, next) && identical(b, handler)
          ? end
          : Catch(source, a, b);
    case Stop(:final call, :final frame):
      final source = value(call);
      return source == call ? end : Stop(source, frame: frame);
    case Unreachable():
      return end;
  }
}
