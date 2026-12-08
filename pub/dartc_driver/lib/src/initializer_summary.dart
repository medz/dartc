part of '../dartc_driver.dart';

enum _InitializerProof() {
  returns,
  unproven,
  exceedsStack,
  reentersFinal,
}

/// An acyclic callee has one summary, independent of call arguments. A
/// recursive trace uses that summary and can grow only one native call chain.
({_InitializerProof reason, Declaration? finalGetter}) _checkInitializer(
  Declaration getter,
  Map<Declaration, MirFunction> bodies,
  Set<Declaration> reached,
  Map<BindingWord, int?> words, {
  required Set<Declaration> lazy,
  required Set<Declaration> finals,
  required int stackBytes,
  required int Function(Declaration) frameBytes,
}) {
  try {
    final proof = _Proof(
      bodies,
      frameBytes,
      lazy,
      finals,
      _acyclic(bodies, reached),
    );
    proof.call(getter, [], _Words({...words}), stackBytes);
    return (reason: .returns, finalGetter: null);
  } on _Unproven catch (failure) {
    return (reason: failure.reason, finalGetter: failure.finalGetter);
  }
}

final class const _Unproven([
  final _InitializerProof reason = .unproven,
  final Declaration? finalGetter,
]) implements Exception;

/// A value can be a known integer, an incoming argument or an incoming word.
/// Null means that the summary says nothing about the value.
final class _Words(final Map<BindingWord, Object?> cells) {
  Object? read(BindingWord word) =>
      cells.containsKey(word) ? cells[word] : word;
  void meet(_Words other) {
    for (final word in {...cells.keys, ...other.cells.keys}) {
      final left = read(word);
      if (left != other.read(word)) cells[word] = null;
    }
  }
}

typedef _Summary = ({Object? value, _Words words, int peak});
typedef _Argument = ({int argument});

final class _Proof(
  final Map<Declaration, MirFunction> bodies,
  final int Function(Declaration) frameBytes,
  final Set<Declaration> lazy,
  final Set<Declaration> finals,
  final Set<Declaration> acyclic,
) {
  final _summaries = <Declaration, _Summary>{};
  final _unbound = <Declaration, _Summary>{};
  final _activeFinals = <Declaration>{};

  _Summary _describe(Declaration id, _Words input, int frame, int available) {
    final body = bodies[id]!;
    var peak = frame;
    final (value, after) = _walk(
      body,
      [for (final (i, _) in body.parameters.indexed) (argument: i)],
      input,
      false,
      (callee, args, words) {
        final summary = _summary(callee, words, available - frame)!;
        if (frame + summary.peak > peak) peak = frame + summary.peak;
        return _apply(summary, args, words);
      },
    );
    return (value: value, words: after, peak: peak);
  }

  _Summary? _summary(Declaration id, _Words words, int available) {
    if (!acyclic.contains(id)) return null;
    final frame = frameBytes(id);
    _checkStack(frame, available);
    final bound = (getter: id, bound: true);
    final summary = switch (lazy.contains(id) ? words.read(bound) : null) {
      0 => _unbound.putIfAbsent(
        id,
        () => _describe(id, _Words({bound: 0}), frame, available),
      ),
      1 => (value: (getter: id, bound: false), words: _Words({}), peak: frame),
      _ => _summaries.putIfAbsent(
        id,
        () => _describe(id, _Words({}), frame, available),
      ),
    };
    _checkStack(summary.peak, available);
    return summary;
  }

  Object? call(
    Declaration id,
    List<Object?> args,
    _Words words,
    int available,
  ) {
    if (_summary(id, words, available) case final summary?) {
      return _apply(summary, args, words);
    }
    final frame = frameBytes(id);
    _checkStack(frame, available);
    final entersFinal =
        finals.contains(id) && words.read((getter: id, bound: true)) != 1;
    if (entersFinal && !_activeFinals.add(id)) {
      throw _Unproven(.reentersFinal, id);
    }
    var followed = false;
    try {
      final (value, after) = _walk(bodies[id]!, args, words, true, (
        id,
        args,
        local,
      ) {
        if (!acyclic.contains(id)) {
          if (followed) throw const _Unproven();
          followed = true;
        }
        return call(id, args, local, available - frame);
      });
      words.cells.addAll(after.cells);
      return value;
    } finally {
      if (entersFinal) _activeFinals.remove(id);
    }
  }
}

void _checkStack(int peak, int available) {
  if (peak > available) throw const _Unproven(.exceedsStack);
}

/// A body is summarized only if its call chain cannot reach a cycle.
Set<Declaration> _acyclic(
  Map<Declaration, MirFunction> bodies,
  Set<Declaration> reached,
) {
  final counts = <Declaration, int>{},
      users = <Declaration, List<Declaration>>{};
  final ready = <Declaration>[], acyclic = <Declaration>{};
  for (final id in reached) {
    final calls = bodies[id]!.callees;
    for (final callee in calls) {
      (users[callee] ??= []).add(id);
    }
    counts[id] = calls.length;
    if (calls.isEmpty) ready.add(id);
  }
  while (ready.isNotEmpty) {
    final id = ready.removeLast();
    acyclic.add(id);
    for (final user in users[id] ?? const []) {
      final left = counts[user]! - 1;
      counts[user] = left;
      if (left == 0) ready.add(user);
    }
  }
  return acyclic;
}

Object? _apply(_Summary summary, List<Object?> args, _Words words) {
  Object? value(Object? part) => switch (part) {
    _Argument(:final argument) => args[argument],
    BindingWord word => words.read(word),
    _ => part,
  };
  final result = value(summary.value);
  words.cells.addAll({
    for (final MapEntry(:key, value: part) in summary.words.cells.entries)
      key: value(part),
  });
  return result;
}

(Object?, _Words) _walk(
  MirFunction body,
  List<Object?> arguments,
  _Words words,
  bool exactBranch,
  Object? Function(Declaration, List<Object?>, _Words) call,
) {
  final inputs = {body.blocks.first.id: (arguments: arguments, words: words)};
  final values = <int, Object?>{};
  (Object?, _Words)? result;
  void send(Edge edge, _Words words) {
    final args = [for (final n in edge.arguments) values[n]];
    final after = _Words({...words.cells});
    if (inputs[edge.block] case final prior?) {
      for (final (i, value) in args.indexed) {
        if (prior.arguments[i] != value) prior.arguments[i] = null;
      }
      prior.words.meet(after);
    } else {
      inputs[edge.block] = (arguments: args, words: after);
    }
  }

  for (final block in body.blocks) {
    final at = inputs[block.id];
    if (at == null) continue;
    for (final (i, p) in block.parameters.indexed) {
      values[p] = at.arguments[i];
    }
    for (final (n, op) in block.definitions) {
      values[n] = _step(op, values, at.words, call);
    }
    switch (block.end) {
      case Return(:final value):
        final next = values[value];
        if (result case (final v, final after)) {
          after.meet(at.words);
          result = (v == next ? v : null, after);
        } else {
          result = (next, at.words);
        }
      case Branch(:final condition, :final yes, :final no):
        if (values[condition] case final int test) {
          send(test != 0 ? yes : no, at.words);
        } else {
          if (exactBranch) throw const _Unproven();
          send(yes, at.words);
          send(no, at.words);
        }
      case Jump(:final edge):
        send(edge, at.words);
    }
  }
  return result!;
}

Object? _step(
  MirOp op,
  Map<int, Object?> values,
  _Words words,
  Object? Function(Declaration, List<Object?>, _Words) call,
) => switch (op) {
  IntLiteral() || IntAdd() || IntSubtract() || IntLess() => _integerValue(
    op,
    (id) => switch (values[id]) {
      final int value => value,
      _ => null,
    },
  ),
  NullLiteral() => null,
  ReadBinding(:final word) => words.read(word),
  WriteBinding(:final word, :final value) => words.cells[word] = values[value],
  StaticCall(:final target, :final arguments) => call(target, [
    for (final a in arguments) values[a],
  ], words),
  _ => throw const _Unproven(),
};
