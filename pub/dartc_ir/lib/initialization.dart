import 'mir.dart';
import 'ssa.dart';

/// A successful assignment permanently binds the variable. When all paths to
/// a read have assigned it, even an unavailable initializer is unreachable.
MirFunction readAssignedBindings(
  MirFunction body,
  Map<Declaration, Declaration> setters,
) {
  final calls = body.callees;
  if (calls.length < 2 || !calls.any(setters.containsKey)) return body;
  final order = {for (final (i, b) in body.blocks.indexed) b.id: i};
  if (body.blocks.any(
    (b) => b.end.edges.any((e) => order[e.block]! <= order[b.id]!),
  )) {
    return body;
  }
  final entries = <int, Set<Declaration>>{};
  final aliases = <int, int>{};
  int use(int n) => aliases[n] ?? n;
  final rewritten = <BasicBlock<MirOp>>[];
  var changed = false;
  for (final block in body.blocks) {
    final assigned = entries[block.id] ?? <Declaration>{};
    final definitions = <(int, MirOp)>[];
    (Declaration, int)? lastWrite;
    for (final (n, op) in block.definitions) {
      if (op is StaticCall && assigned.contains(op.target)) {
        if (lastWrite case (final getter, final value)
            when getter == op.target) {
          aliases[n] = value;
        } else {
          definitions.add((n, ReadBinding((getter: op.target, bound: false))));
        }
        changed = true;
        continue;
      }
      lastWrite = null;
      if (op is StaticCall) {
        if (setters[op.target] case final getter?) {
          assigned.add(getter);
          lastWrite = (getter, use(op.arguments.single));
        }
      }
      definitions.add((n, aliases.isEmpty ? op : mapMirInputs(op, use)));
    }
    for (final edge in block.end.edges) {
      final incoming = entries[edge.block];
      if (incoming == null) {
        entries[edge.block] = {...assigned};
      } else {
        incoming.retainAll(assigned);
      }
    }
    final end = aliases.isEmpty
        ? block.end
        : mapTransfer(block.end, use, (id) => id);
    rewritten.add(BasicBlock(block.id, block.parameters, definitions, end));
  }
  return changed ? MirFunction(body.declaration, rewritten) : body;
}

/// Proves that an unbound integer getter returns despite reentry. Words that
/// a caller may already have written start unknown. A missing set means any
/// word may have been written.
bool initializerReturns(
  Declaration getter,
  Map<Declaration, MirFunction> functions,
  Set<Declaration> reached,
  Set<BindingWord>? writtenBefore,
) {
  final run = _Evaluation();
  for (final id in reached) {
    final body = functions[id];
    if (body == null) return false;
    run.blocks[id] = {for (final b in body.blocks) b.id: b};
    for (final word in body.bindingWords) {
      run.slots.putIfAbsent(word, () => run.slots.length);
    }
    for (final b in body.blocks) {
      for (final (_, op) in b.definitions) {
        if (op is IntLiteral) run.constants.add(op.value);
      }
    }
  }
  final words = [
    for (final word in run.slots.keys)
      if (word == (getter: getter, bound: true) ||
          writtenBefore?.contains(word) == false)
        0
      else
        null,
  ];
  try {
    run.call(getter, [], words);
    return true;
  } on _Unproven {
    return false;
  }
}

final class const _Unproven() implements Exception;

/// Integers outside the finite set of literals become unknown. Repeating an
/// active call state or taking a control-flow back edge ends the proof.
final class _Evaluation() {
  final blocks = <Declaration, Map<int, BasicBlock<MirOp>>>{};
  final slots = <BindingWord, int>{};
  final constants = {0, 1};
  final _active = <(Declaration, String, String)>{};

  int? call(Declaration id, List<int?> arguments, List<int?> words) {
    final state = (id, arguments.join(','), words.join(','));
    if (!_active.add(state)) throw const _Unproven();
    final graph = blocks[id]!, entry = graph.values.first;
    final values = {
      for (final (i, p) in entry.parameters.indexed) p: arguments[i],
    };
    final result = _path(graph, entry, values, words);
    _active.remove(state);
    return result;
  }

  int? _path(
    Map<int, BasicBlock<MirOp>> graph,
    BasicBlock<MirOp> block,
    Map<int, int?> values,
    List<int?> words,
  ) {
    while (true) {
      for (final (n, op) in block.definitions) {
        values[n] = _apply(op, values, words);
      }
      final end = block.end;
      if (end is Return) return values[end.value];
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
      block = graph[edge.block]!;
      for (final (i, p) in block.parameters.indexed) {
        values[p] = args[i];
      }
    }
  }

  int? _apply(MirOp op, Map<int, int?> values, List<int?> words) {
    switch (op) {
      case IntLiteral(:final value):
        return value;
      case ReadBinding(:final word):
        return words[slots[word]!];
      case WriteBinding(:final word, :final value):
        return words[slots[word]!] = values[value];
      case StaticCall(:final target, :final arguments):
        return call(target, [for (final n in arguments) values[n]], words);
      case IntAdd(:final left, :final right) ||
          IntSubtract(:final left, :final right) ||
          IntLess(:final left, :final right):
        final a = values[left], b = values[right];
        if (a == null || b == null) return null;
        if (op is IntLess) return a < b ? 1 : 0;
        final value = op is IntAdd ? a + b : a - b;
        return constants.contains(value) ? value : null;
      default:
        throw const _Unproven();
    }
  }
}
