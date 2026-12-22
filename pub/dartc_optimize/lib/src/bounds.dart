part of '../dartc_optimize.dart';

/// Facts that hold at every arrival, including a loop's back edges.
/// [small] is a signed upper bound. With [nonnegative] it permits adding
/// any two such values without wrapping into the negative half.
enum IndexFact() {
  nonnegative,
  small,
  below,
}

/// Each analysis follows one invariant length through ordinary integer
/// operations. [last] names the inclusive upper bound for length = last+1.
final class IndexRanges._(
  final _LoopGraph _graph,
  final ValueId length,
  final ValueId? last,
  final bool _constant,
) {
  static const _positive = 1, _small = 2, _below = 4;

  /// The unsigned test held. This says more only if the length is not negative.
  static const _tested = 8;
  final _entry = <BlockId, List<int>>{};
  final _ends = <BlockId, Transfer>{};

  MirFunction get body => _graph.body;

  bool _covers(ValueId list) => switch (_graph.ops[list]) {
    NewByteList(length: final n) => n == length,
    _ => false,
  };

  bool holds(BlockId block, ValueId value, IndexFact fact) =>
      (_entry[block]![value.index] & (1 << fact.index)) != 0;

  static Iterable<IndexRanges> analyze(MirFunction f) sync* {
    final entry = f.blocks.first;
    final lengths = <ValueId>{}, limits = <ValueId>{}, checks = <ValueId>{};
    final strings = <ValueId, ValueId>{};
    for (final b in f.blocks) {
      for (final (id, op) in b.definitions) {
        if (op is NewByteList) lengths.add(op.length);
        if (op is IntLess) limits.add(op.right);
        if (op is IntBelow) checks.add(op.right);
        if (op is StringLength) strings[id] = op.value;
      }
    }
    // A check can only repeat a test when both name one length.
    lengths.addAll(limits.where(checks.contains));
    if (lengths.isEmpty) return;
    final graph = _LoopGraph(f);
    final ops = graph.ops;
    final fixed = {...entry.parameters, ...entry.definitions.map((d) => d.$1)};
    for (final length in lengths) {
      final constant = fixed.contains(strings[length] ?? length);
      // A length read inside a loop only bounds what is tested after it.
      if (!constant && !ops.containsKey(length)) continue;
      final last = switch (ops[length]) {
        IntAdd(:final left, :final right)
            when constant && _literalIs(ops[right], 1) =>
          left,
        _ => null,
      };
      yield IndexRanges._(graph, length, last, constant).._solve();
    }
  }

  // After the first arrival a join can only delete facts. A removed bit
  // can never return. Revisit a successor only when its input changes.
  void _solve() {
    final blocks = _graph.blocks;
    final first = body.blocks.first.id;
    _entry[first] = List.filled(body.valueLimit, 0);
    final pending = {first};
    while (pending.isNotEmpty) {
      final id = pending.first;
      pending.remove(id);
      final b = blocks[id]!, facts = _entry[id]!.toList();
      for (final (v, op) in b.definitions) {
        if (v == length && !_constant) {
          for (var i = 0; i < facts.length; i++) {
            facts[i] &= ~(_below | _tested);
          }
        }
        facts[v.index] = _define(facts, op);
      }
      final end = _test(b.end);
      _ends[id] = _simplify(facts, end);
      // Follow both original paths, including a check that will fold.
      for (final (number, edge) in end.edges.indexed) {
        final out = facts.toList();
        if (end is Branch) _assume(out, end, number == 0);
        final args = [for (final arg in edge.arguments) out[arg.index]];
        for (final (i, v) in blocks[edge.block]!.parameters.indexed) {
          out[v.index] = args[i];
        }
        if (_merge(edge.block, out)) pending.add(edge.block);
      }
    }
  }

  bool _merge(BlockId id, List<int> values) {
    final previous = _entry[id];
    if (previous == null) {
      _entry[id] = values;
      return true;
    }
    var changed = false;
    for (var i = 0; i < previous.length; i++) {
      final both = previous[i] & values[i];
      if (both == previous[i]) continue;
      previous[i] = both;
      changed = true;
    }
    return changed;
  }

  int _define(List<int> facts, MirOp op) {
    switch (op) {
      case IntLiteral(:final value):
        return (value >= 0 ? _positive : 0) | (value < 1 << 62 ? _small : 0);
      case IntAdd(:final left, :final right):
        const safe = _positive | _small;
        // The successor of an index below the length cannot overflow.
        const inside = _positive | _below;
        return facts[left.index] & facts[right.index] & safe == safe ||
                facts[left.index] & inside == inside &&
                    _literalIs(_graph.ops[right], 1)
            ? _positive
            : 0;
      case StringLength():
        return _positive | _small;
      case NewByteList() when op.length == length:
        facts[length.index] |= _small | _positive;
        if (last case final stop?) facts[stop.index] |= _small;
      default:
        break;
    }
    return 0;
  }

  Transfer _test(Transfer original) {
    if (original is! Branch) return original;
    var end = original;
    // Each zero test uses a strictly earlier definition.
    while (true) {
      final op = _graph.ops[end.condition];
      if (op is! WordEquals || !_literalIs(_graph.ops[op.right], 0)) break;
      end = Branch(op.left, end.no, end.yes);
    }
    return end;
  }

  void _assume(List<int> facts, Branch end, bool yes) {
    final test = _graph.ops[end.condition];
    if (test is IntBelow && yes && test.right == length) {
      facts[test.left.index] |= _tested;
      if (facts[length.index] & _positive != 0) {
        facts[test.left.index] |=
            _positive | _below | (facts[length.index] & _small);
      }
    }
    if (test case IntLess(:final left, :final right)) {
      if (yes && right == length) {
        facts[left.index] |= _below | (facts[right.index] & _small);
      }
      if (!yes && _literalIs(_graph.ops[right], 0)) {
        facts[left.index] |= _positive;
      }
      if (!yes && left == last && facts[left.index] & _small != 0) {
        facts[right.index] |= _small | _below;
      }
    }
  }

  Transfer _simplify(List<int> facts, Transfer end) {
    if (end is! Branch) return end;
    final test = _graph.ops[end.condition];
    if (test is IntBelow && test.right == length) {
      const inside = _positive | _below;
      final known = facts[test.left.index];
      return known & _tested != 0 || known & inside == inside
          ? Jump(end.yes)
          : end;
    }
    if (test case IntLess(:final left, :final right)) {
      final known = facts[left.index];
      if (known & _positive != 0 && _literalIs(_graph.ops[right], 0)) {
        return Jump(end.no);
      }
      if (known & _below != 0 && right == length) return Jump(end.yes);
    }
    return end;
  }
}

MirFunction _simplifyIndexChecks(MirFunction f) {
  final changed = <BlockId, Transfer>{};
  for (final ranges in IndexRanges.analyze(f)) {
    for (final b in f.blocks) {
      final end = ranges._ends[b.id];
      if (end != null && end != b.end && changed[b.id] is! Jump) {
        changed[b.id] = end;
      }
    }
  }
  if (changed.isEmpty) return f;
  final live = _reachable([
    for (final b in f.blocks)
      if (changed[b.id] case final end?)
        BasicBlock(b.id, b.parameters, b.definitions, end, cold: b.cold)
      else
        b,
  ]).toList();
  return f.withBlocks(pruneUnusedTests(live));
}

/// Drop unused literal and test chains. Returns, branches and arguments
/// on every outgoing edge are uses, including those on back edges.
List<BasicBlock<MirOp>> pruneUnusedTests(List<BasicBlock<MirOp>> blocks) {
  final tests = <ValueId, MirOp>{}, pending = <ValueId>[];
  for (final b in blocks) {
    for (final (v, op) in b.definitions) {
      if (op is IntLiteral ||
          op is WordEquals ||
          op is IntLess ||
          op is IntBelow) {
        tests[v] = op;
      } else {
        pending.addAll(mirInputs(op));
      }
    }
    if (b.end case Return(:final value)) pending.add(value);
    if (b.end case Branch(:final condition)) pending.add(condition);
    for (final e in b.end.edges) {
      pending.addAll(e.arguments);
    }
  }
  while (pending.isNotEmpty) {
    final op = tests.remove(pending.removeLast());
    if (op != null) pending.addAll(mirInputs(op));
  }
  return [
    for (final b in blocks)
      BasicBlock(
        b.id,
        b.parameters,
        b.definitions.where((d) => !tests.containsKey(d.$1)),
        b.end,
        cold: b.cold,
      ),
  ];
}
