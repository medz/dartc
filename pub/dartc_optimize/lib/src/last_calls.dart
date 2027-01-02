part of '../dartc_optimize.dart';

/// Lets calls with a line that end a function in [bodies] keep its frame, since
/// a stack trace shows that, where they would be jumps. They stay jumps on a
/// circle of such calls, or a program would run out of stack only for its
/// traces.
void keepFrames(Map<Declaration, MirFunction> bodies) {
  final circles = circlesOf(
    bodies.map((id, body) => MapEntry(id, lastCallees(body))),
  );
  bodies.updateAll((_, body) => keepFrame(body, circles));
}

/// The functions whose calls can end [body]. Null stands for a call through a
/// value.
Set<Declaration?> lastCallees(MirFunction body) => {
  for (final b in body.blocks)
    if (_endingCall(b) case final at?)
      switch (b.definitions[at].$2) {
        StaticCall(:final target) => target,
        _ => null,
      },
};

/// Numbers the functions by the circles of the calls in [last], which ends each.
Map<Declaration?, int> circlesOf(
  Map<Declaration, Iterable<Declaration?>> last,
) =>
    // A call through a value can lead to any function.
    _circles<Declaration?>({null: last.keys, ...last});

/// What [keepFrames] makes of [body] where those are the [circles].
MirFunction keepFrame(MirFunction body, Map<Declaration?, int> circles) =>
    body.withBlocks([
      for (final b in body.blocks)
        if (_endingCall(b) case final at?)
          b.replacing(
            (value, op) =>
                value == b.definitions[at].$1 &&
                    op is StaticCall &&
                    circles[op.target] != circles[body.declaration]
                ? op.atLine(op.line?.keepingFrame)
                : op,
          )
        else
          b,
    ]);

/// Where the call is that [b] may end in without coming back. One that always
/// gives null can take the place of the null after it.
int? _endingCall(BasicBlock<MirOp> b) {
  if (failureIn(b) case final at?) return at;
  if (b.end is! Return && b.end is! Jump) return null;
  final at = b.definitions.lastIndexWhere((d) => d.$2 is! NullLiteral);
  if (at < 0) return null;
  final op = b.definitions[at].$2;
  return op is StaticCall || op is Invoke ? at : null;
}

/// A number for each node of [next], which has what follows each. Two have the
/// same if each can be reached from the other.
Map<T, int> _circles<T>(Map<T, Iterable<T>> next) {
  final numbers = <T, int>{}, circles = <T, int>{};
  // The nodes without a circle yet, and the first number of each group of them
  // that is known to be on one.
  final open = <T>[], firsts = <int>[];
  final ways = <(T, Iterator<T>)>[];
  void enter(T node) {
    firsts.add(numbers[node] = numbers.length);
    open.add(node);
    ways.add((node, next[node]!.iterator));
  }

  for (final start in next.keys) {
    if (!numbers.containsKey(start)) enter(start);
    while (ways.isNotEmpty) {
      final (node, rest) = ways.last;
      if (rest.moveNext()) {
        final to = rest.current;
        if (!next.containsKey(to)) continue;
        if (!numbers.containsKey(to)) {
          enter(to);
        } else if (!circles.containsKey(to)) {
          while (firsts.last > numbers[to]!) {
            firsts.removeLast();
          }
        }
        continue;
      }
      ways.removeLast();
      if (firsts.last != numbers[node]) continue;
      firsts.removeLast();
      while (!circles.containsKey(node)) {
        circles[open.removeLast()] = numbers[node]!;
      }
    }
  }
  return circles;
}
