import 'mir.dart';
import 'ssa.dart';

enum InitializerProof() {
  returns,
  unproven,
  exceedsStack,
}

/// Whether the unbound getter returns within the native frame space supported
/// for recursive initialization. [frameBytes] is a positive upper bound in
/// both MIR modes. Words that a caller may have set start unknown.
InitializerProof checkInitializer(
  Declaration getter,
  Map<Declaration, MirFunction> functions,
  Set<Declaration> reached,
  Set<BindingWord>? writtenBefore, {
  required int stackBytes,
  required int Function(Declaration) frameBytes,
}) {
  final slots = <BindingWord, int>{};
  final blocks = <Declaration, Map<int, BasicBlock<MirOp>>>{};
  for (final id in reached) {
    final body = functions[id];
    if (body == null) return .unproven;
    blocks[id] = {for (final b in body.blocks) b.id: b};
    for (final b in body.blocks) {
      for (final (_, op) in b.definitions) {
        switch (op) {
          case ReadBinding(:final word) || WriteBinding(:final word):
            slots.putIfAbsent(word, () => slots.length);
          case IntLiteral() ||
              IntAdd() ||
              IntSubtract() ||
              IntLess() ||
              StaticCall():
            break;
          default:
            return .unproven;
        }
      }
    }
  }
  final words = [
    for (final word in slots.keys)
      if (word == (getter: getter, bound: true) ||
          writtenBefore?.contains(word) == false)
        0
      else
        null,
  ];
  try {
    _Evaluation(blocks, slots, frameBytes).call(getter, [], words, stackBytes);
    return .returns;
  } on _Unproven catch (failure) {
    return failure.reason;
  }
}

final class const _Unproven([final InitializerProof reason = .unproven])
    implements Exception;

typedef _State = (Declaration, String, String);
typedef _Result = ({int? value, int peak});

/// Each call reserves a positive native frame; inside a frame edges only go
/// forward. A cache hit has the same writes and peak as the original call.
final class _Evaluation(
  final Map<Declaration, Map<int, BasicBlock<MirOp>>> blocks,
  final Map<BindingWord, int> slots,
  final int Function(Declaration) frameBytes,
) {
  final _active = <_State>{};
  final _completed = <_State, (_Result, List<int?>)>{};

  _Result call(
    Declaration id,
    List<int?> arguments,
    List<int?> words,
    int available,
  ) {
    final frame = frameBytes(id);
    if (frame > available) throw const _Unproven(.exceedsStack);
    final state = (id, arguments.join(','), words.join(','));
    if (_completed[state] case (final result, final after)) {
      if (result.peak > available) throw const _Unproven(.exceedsStack);
      words.setAll(0, after);
      return result;
    }
    if (!_active.add(state)) throw const _Unproven();
    final body = blocks[id]!;
    var block = body.values.first, peak = frame;
    final values = {
      for (final (i, p) in block.parameters.indexed) p: arguments[i],
    };
    while (true) {
      for (final (n, op) in block.definitions) {
        switch (op) {
          case StaticCall(:final target, arguments: final args):
            final child = call(
              target,
              [for (final a in args) values[a]],
              words,
              available - frame,
            );
            values[n] = child.value;
            if (frame + child.peak > peak) peak = frame + child.peak;
          case IntLiteral(:final value):
            values[n] = value;
          case ReadBinding(:final word):
            values[n] = words[slots[word]!];
          case WriteBinding(:final word, :final value):
            values[n] = words[slots[word]!] = values[value];
          case IntAdd(:final left, :final right) ||
              IntSubtract(:final left, :final right) ||
              IntLess(:final left, :final right):
            final a = values[left], b = values[right];
            values[n] = a == null || b == null
                ? null
                : switch (op) {
                    IntAdd() => a + b,
                    IntSubtract() => a - b,
                    _ => a < b ? 1 : 0,
                  };
          default:
            throw const _Unproven();
        }
      }
      final end = block.end;
      if (end is Return) {
        final result = (value: values[end.value], peak: peak);
        _active.remove(state);
        _completed[state] = (result, [...words]);
        return result;
      }
      final Edge edge;
      if (end is Branch) {
        final test = values[end.condition];
        if (test == null) throw const _Unproven();
        edge = test != 0 ? end.yes : end.no;
      } else {
        edge = (end as Jump).edge;
      }
      if (edge.block <= block.id) throw const _Unproven();
      final args = [for (final n in edge.arguments) values[n]];
      block = body[edge.block]!;
      for (final (i, p) in block.parameters.indexed) {
        values[p] = args[i];
      }
    }
  }
}
