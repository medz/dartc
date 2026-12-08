part of '../dartc_driver.dart';

enum _InitializerProof() {
  returns,
  unproven,
  exceedsStack,
}

/// An acyclic callee has one summary, independent of call arguments. A
/// recursive trace uses that summary and can grow only one native call chain.
_InitializerProof _checkInitializer(
  Declaration getter,
  Map<Declaration, MirFunction> bodies,
  Set<Declaration> reached,
  Map<BindingWord, int?> words, {
  required Set<Declaration> lazy,
  required int stackBytes,
  required int Function(Declaration) frameBytes,
}) {
  try {
    final proof = _Proof(bodies, frameBytes, lazy)..summarize(reached);
    proof.call(getter, [], _Words({...words}), stackBytes);
    return .returns;
  } on _Unproven catch (failure) {
    return failure.reason;
  }
}

final class const _Unproven([final _InitializerProof reason = .unproven])
    implements Exception;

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
) {
  final _summaries = <Declaration, _Summary>{};
  final _unbound = <Declaration, _Summary>{};

  void summarize(Set<Declaration> reached) {
    final counts = <Declaration, int>{},
        users = <Declaration, List<Declaration>>{};
    final ready = <Declaration>[];
    for (final id in reached) {
      final calls = bodies[id]!.callees;
      for (final callee in calls) {
        (users[callee] ??= []).add(id);
      }
      counts[id] = calls.length;
      if (counts[id] == 0) ready.add(id);
    }
    while (ready.isNotEmpty) {
      final id = ready.removeLast();
      _summaries[id] = _describe(id, _Words({}));
      if (lazy.contains(id)) {
        _unbound[id] = _describe(id, _Words({(getter: id, bound: true): 0}));
      }
      for (final user in users[id] ?? const []) {
        final left = counts[user]! - 1;
        counts[user] = left;
        if (left == 0) ready.add(user);
      }
    }
  }

  _Summary _describe(Declaration id, _Words input) {
    final body = bodies[id]!, frame = frameBytes(id);
    var peak = frame;
    final (value, after) = _walk(
      body,
      [for (final (i, _) in body.parameters.indexed) (argument: i)],
      input,
      false,
      (callee, args, words) {
        final summary = _summary(callee, words)!;
        if (frame + summary.peak > peak) peak = frame + summary.peak;
        return _apply(summary, args, words);
      },
    );
    return (value: value, words: after, peak: peak);
  }

  _Summary? _summary(Declaration id, _Words words) {
    final general = _summaries[id];
    if (general == null || !lazy.contains(id)) return general;
    return switch (words.read((getter: id, bound: true))) {
      0 => _unbound[id]!,
      1 => (
        value: (getter: id, bound: false),
        words: _Words({}),
        peak: frameBytes(id),
      ),
      _ => general,
    };
  }

  Object? call(
    Declaration id,
    List<Object?> args,
    _Words words,
    int available,
  ) {
    if (_summary(id, words) case final summary?) {
      if (summary.peak > available) throw const _Unproven(.exceedsStack);
      return _apply(summary, args, words);
    }
    final frame = frameBytes(id);
    if (frame > available) throw const _Unproven(.exceedsStack);
    var followed = false;
    final (value, after) = _walk(bodies[id]!, args, words, true, (
      id,
      args,
      local,
    ) {
      if (!_summaries.containsKey(id)) {
        if (followed) throw const _Unproven();
        followed = true;
      }
      return call(id, args, local, available - frame);
    });
    words.cells.addAll(after.cells);
    return value;
  }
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
  IntLiteral(:final value) => value,
  NullLiteral() => null,
  ReadBinding(:final word) => words.read(word),
  WriteBinding(:final word, :final value) => words.cells[word] = values[value],
  StaticCall(:final target, :final arguments) => call(target, [
    for (final a in arguments) values[a],
  ], words),
  IntAdd(:final left, :final right) ||
  IntSubtract(:final left, :final right) ||
  IntLess(:final left, :final right) => switch ((values[left], values[right])) {
    (final int a, final int b) => switch (op) {
      IntAdd() => a + b,
      IntSubtract() => a - b,
      _ => a < b ? 1 : 0,
    },
    _ => null,
  },
  _ => throw const _Unproven(),
};
