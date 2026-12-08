import 'mir.dart';
import 'ssa.dart';

part 'src/initializer_rank.dart';

/// Proves that an unbound integer getter returns despite reentry. Words that
/// a caller may already have written start unknown. A missing set means any
/// word may have been written.
bool initializerReturns(
  Declaration getter,
  Map<Declaration, MirFunction> functions,
  Set<Declaration> reached,
  Set<BindingWord>? writtenBefore,
) {
  final graph = _Graph();
  for (final id in reached) {
    final body = functions[id];
    if (body == null) return false;
    graph.blocks[id] = {for (final b in body.blocks) b.id: b};
    for (final b in body.blocks) {
      for (final (_, op) in b.definitions) {
        if (op case ReadBinding(:final word) || WriteBinding(:final word)) {
          final slot = graph.slots.putIfAbsent(word, () => graph.slots.length);
          if (op is WriteBinding) graph.written.add(slot);
        }
      }
    }
  }
  final words = [
    for (final word in graph.slots.keys)
      if (word == (getter: getter, bound: true) ||
          writtenBefore?.contains(word) == false)
        0
      else
        null,
  ];
  try {
    _Concrete(graph).call(getter, [], words);
    return true;
  } on _Unproven {
    return false;
  }
}

final class const _Unproven() implements Exception;

final class _Graph() {
  final blocks = <Declaration, Map<int, BasicBlock<MirOp>>>{};
  final slots = <BindingWord, int>{};
  final written = <int>{};

  /// An inductive call returns, but its result and writes are not known.
  void forget<T>(List<T?> words) {
    for (final slot in written) {
      words[slot] = null;
    }
  }
}

typedef _State = (Declaration, String, String);

abstract class _Evaluation<T>(final _Graph graph) {
  final _active = <_State>{};
  final _completed = <_State, (T?, List<T?>)>{};

  T literal(int value);
  T? binary(MirOp op, T left, T right);
  bool? truth(T? value);

  T? call(Declaration id, List<T?> arguments, List<T?> words) {
    final state = (id, arguments.join(','), words.join(','));
    if (!_active.add(state)) throw const _Unproven();
    try {
      if (_completed[state] case (final result, final after)) {
        words.setAll(0, after);
        return result;
      }
      final result = evaluate(id, arguments, words);
      _completed[state] = (result, [...words]);
      return result;
    } finally {
      _active.remove(state);
    }
  }

  T? evaluate(Declaration id, List<T?> arguments, List<T?> words);

  T? path(Declaration id, List<T?> arguments, List<T?> words) {
    final blocks = graph.blocks[id]!;
    var block = blocks.values.first;
    final values = {
      for (final (i, p) in block.parameters.indexed) p: arguments[i],
    };
    while (true) {
      for (final (n, op) in block.definitions) {
        values[n] = switch (op) {
          IntLiteral(:final value) => literal(value),
          ReadBinding(:final word) => words[graph.slots[word]!],
          WriteBinding(:final word, :final value) =>
            words[graph.slots[word]!] = values[value],
          StaticCall(:final target, :final arguments) => call(target, [
            for (final n in arguments) values[n],
          ], words),
          IntAdd(:final left, :final right) ||
          IntSubtract(:final left, :final right) ||
          IntLess(:final left, :final right) => switch ((
            values[left],
            values[right],
          )) {
            (final a?, final b?) => binary(op, a, b),
            _ => null,
          },
          _ => throw const _Unproven(),
        };
      }
      final end = block.end;
      if (end is Return) return values[end.value];
      final Edge edge;
      if (end is Branch) {
        final test = truth(values[end.condition]);
        if (test == null) throw const _Unproven();
        edge = test ? end.yes : end.no;
      } else {
        edge = (end as Jump).edge;
      }
      if (edge.block <= block.id) throw const _Unproven();
      final args = [for (final n in edge.arguments) values[n]];
      block = blocks[edge.block]!;
      for (final (i, p) in block.parameters.indexed) {
        values[p] = args[i];
      }
    }
  }
}

/// Exact native arithmetic until a call repeats the signs of its inputs. Such
/// a call needs an inductive proof instead of unrolling up to the word limit.
final class _Concrete(super.graph) extends _Evaluation<int> {
  final _entries = <_State, List<int?>>{};

  @override
  int literal(int value) => value;
  @override
  bool? truth(int? value) => value == null ? null : value != 0;
  @override
  int binary(MirOp op, int left, int right) => switch (op) {
    IntLess() => left < right ? 1 : 0,
    IntAdd() => left + right,
    _ => left - right,
  };

  @override
  int? evaluate(Declaration id, List<int?> arguments, List<int?> words) {
    String signs(List<int?> xs) => xs.map((x) => x?.sign).join(',');
    final shape = (id, signs(arguments), signs(words));
    final input = [...arguments, ...words];
    if (_entries[shape] case final previous?) {
      for (var i = 0; i < input.length; i++) {
        final old = previous[i], now = input[i];
        if (old == null || now == null || old == now) continue;
        if (_ranked(graph, id, input, arguments.length, i, now > old)) {
          graph.forget(words);
          return null;
        }
      }
      throw const _Unproven();
    }
    _entries[shape] = input;
    try {
      return path(id, arguments, words);
    } finally {
      _entries.remove(shape);
    }
  }
}
