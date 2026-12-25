import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';

/// Makes one condition of tests that together choose between two sets of
/// values, as in `a && (b || c) ? x : y`. Conditional comparisons take no more
/// instructions than the branches do, and there is nothing to foresee. Of two
/// choices, one of which only leads to the other, they leave one.
LirFunction joinTests(LirFunction function) {
  final joined = _JoinedTests(function);
  return joined.changed ? joined.result() : function;
}

/// A test whose value `when` settles the choice for `edge`. Otherwise the next
/// one does.
typedef _Step = ({ValueId condition, bool when, Edge edge});

/// Two tests that make one.
final class _Tests(
  final ValueId left,
  final ValueId right, {
  required final bool any,
  required final bool negated,
}) {
  @override
  bool operator ==(Object other) =>
      other is _Tests &&
      left == other.left &&
      right == other.right &&
      any == other.any &&
      negated == other.negated;

  @override
  int get hashCode => Object.hash(left, right, any, negated);
}

/// A choice between two values by two tests, in place of one that takes another
/// choice, [taken].
final class _Nested(
  final ValueId taken,
  final _Tests tests,
  final ValueId ifTrue,
  final ValueId ifFalse,
);

final class _JoinedTests(final LirFunction _function) {
  final _constants = <ValueId, int>{};
  final _comparisons = <ValueId, Comparison>{};
  final _uses = <ValueId, int>{};
  final _entries = <BlockId, int>{};
  late final _blocks = {for (final b in _function.blocks) b.id: b};
  late var _next = _function.valueLimit;

  bool changed = false;

  this {
    for (final b in _function.blocks) {
      for (final (id, op) in b.definitions) {
        if (op case ConstI64(:final bits)) _constants[id] = bits;
        if (op is Comparison) _comparisons[id] = op;
        op.inputs.forEach(_use);
      }
      b.end.inputs.forEach(_use);
      for (final edge in b.end.edges) {
        _entries.update(edge.block, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    _function.blocks.forEach(_combine);
    for (final b in _function.blocks) {
      if (!b.cold && _blocks.containsKey(b.id)) _join(_blocks[b.id]!);
      if (_blocks.containsKey(b.id)) _nest(b.id);
    }
  }

  void _use(ValueId v) => _uses.update(v, (n) => n + 1, ifAbsent: () => 1);

  /// Adds [op] to [definitions] under a name of its own.
  ValueId _define(List<(ValueId, WordOp)> definitions, WordOp op) {
    final id = ValueId(_next++);
    changed = true;
    definitions.add((id, op));
    if (op case ConstI64(:final bits)) _constants[id] = bits;
    if (op is Comparison) _comparisons[id] = op;
    op.inputs.forEach(_use);
    return id;
  }

  LirFunction result() => _function.withBlocks(_blocks.values);

  /// Makes one test of two whose results an operation combines.
  void _combine(BasicBlock<WordOp> b) {
    final definitions = [...b.definitions];
    final own = {for (final (id, _) in definitions) id};
    bool joins(ValueId v) =>
        own.contains(v) && _uses[v] == 1 && _comparisons.containsKey(v);
    for (final (i, (id, op)) in definitions.indexed) {
      if (op
          case AndI64(:final left, :final right) ||
              OrI64(:final left, :final right)
          when joins(left) && joins(right)) {
        final (first, last) = _isShort(left) ? (left, right) : (right, left);
        if (!_isShort(first)) continue;
        final test = JoinedTest(first, last, any: op is OrI64, negated: false);
        definitions[i] = (id, _comparisons[id] = test);
        changed = true;
      }
    }
    _blocks[b.id] = b.changed(definitions: definitions);
  }

  void _join(BasicBlock<WordOp> first) {
    final steps = <_Step>[], chain = [first];
    late Edge otherwise;
    while (true) {
      final end = chain.last.end;
      if (end is! Branch) return;
      final (condition, holds) = _positive(end.condition);
      final (yes, no) = holds ? (end.yes, end.no) : (end.no, end.yes);
      final next = _continues(no) ? no : yes;
      if (!_continues(next)) {
        steps.add((condition: condition, when: true, edge: yes));
        otherwise = no;
        break;
      }
      if (!_isShort(condition)) return;
      steps.add(
        identical(next, no)
            ? (condition: condition, when: true, edge: yes)
            : (condition: condition, when: false, edge: no),
      );
      chain.add(_blocks[next.block]!);
    }
    if (steps.length == 1) return;
    final wanted = _choice(steps.last.edge), other = _choice(otherwise);
    if (wanted == null || other == null) return;
    if (wanted.block != other.block || _same(wanted, other)) return;
    final results = <bool>[];
    for (final (condition: _, when: _, :edge) in steps) {
      final choice = _choice(edge);
      if (choice == null) return;
      final first = _same(choice, wanted);
      if (!first && !_same(choice, other)) return;
      results.add(first);
    }
    _replace(chain, steps, results, wanted, other);
  }

  /// The condition without its negations, and whether that is the same.
  (ValueId, bool) _positive(ValueId condition) {
    if (_comparisons[condition] case EqualI64(:final left, :final right)
        when _constants[right] == 0 && _comparisons.containsKey(left)) {
      final (inner, holds) = _positive(left);
      return (inner, !holds);
    }
    return (condition, true);
  }

  /// Whether [edge] leads to nothing but a further test.
  bool _continues(Edge edge) {
    final b = _blocks[edge.block]!;
    return _entries[b.id] == 1 &&
        !b.cold &&
        b.parameters.isEmpty &&
        b.end is Branch &&
        b.definitions.every((d) => d.$2 is ConstI64 || d.$2 is Comparison);
  }

  /// Whether one conditional comparison makes the test. It has room for the
  /// constant, if there is one.
  bool _isShort(ValueId condition) => switch (_comparisons[condition]) {
    final CompareI64 test => test.inputs.every(
      (v) => (_constants[v] ?? 0).abs() < 32,
    ),
    JoinedTest() => false,
    _ => true,
  };

  /// Where [edge] leads through a block that only makes constants.
  Edge? _choice(Edge edge) {
    final b = _blocks[edge.block]!;
    if (b.cold) return null;
    return switch (b.end) {
      Jump(edge: final onward)
          when b.parameters.isEmpty &&
              b.definitions.every((d) => d.$2 is ConstI64) =>
        onward,
      _ => edge,
    };
  }

  bool _same(Edge a, Edge b) =>
      a.block == b.block &&
      a.arguments.indexed.every((at) => _equal(at.$2, b.arguments[at.$1]));

  /// Makes one choice of each that takes one value of another choice or that
  /// itself. The tests need to have no other use, for which they would be made
  /// again.
  void _nest(BlockId block) {
    final b = _blocks[block]!;
    final ops = {for (final (id, op) in b.definitions) id: op};
    final found = <ValueId, _Nested>{};
    final joined = <_Tests, int>{};
    for (final (id, op) in b.definitions) {
      if (op is! SelectI64) continue;
      final nested = _outer(op, ops);
      if (nested == null || found.containsKey(nested.taken)) continue;
      found[id] = nested;
      joined.update(nested.tests, (n) => n + 1, ifAbsent: () => 1);
    }
    found.removeWhere((id, nested) {
      final outer = (ops[id] as SelectI64).condition;
      final count = joined[nested.tests];
      return _uses[outer] != count || _uses[nested.tests.right] != count;
    });
    if (found.isEmpty) return;

    final definitions = <(ValueId, WordOp)>[];
    final tests = <_Tests, ValueId>{};
    for (final (id, op) in b.definitions) {
      final nested = found[id];
      if (nested == null) {
        definitions.add((id, op));
        continue;
      }
      final _Tests(:left, :right, :any, :negated) = nested.tests;
      final choice = SelectI64(
        tests[nested.tests] ??= _define(
          definitions,
          JoinedTest(left, right, any: any, negated: negated),
        ),
        nested.ifTrue,
        nested.ifFalse,
      );
      choice.inputs.forEach(_use);
      op.inputs.forEach(_unuse);
      definitions.add((id, choice));
    }
    final kept = <(ValueId, WordOp)>[];
    for (final (id, op) in definitions.reversed) {
      if ((op is SelectI64 || op is Comparison) && _uses[id] == 0) {
        op.inputs.forEach(_unuse);
      } else {
        kept.add((id, op));
      }
    }
    _blocks[block] = b.changed(definitions: kept.reversed);
    _nest(block);
  }

  /// The one choice that [outer] is with that of [ops] which it takes. An
  /// inner one that also increments or negates stays.
  _Nested? _outer(SelectI64 outer, Map<ValueId, WordOp> ops) {
    final (left, holds) = _positive(outer.condition);
    if (!_isShort(left)) return null;
    bool alters(ValueId v) =>
        _uses[v] == 1 && (ops[v] is AddI64 || ops[v] is SubI64);
    for (final first in const [true, false]) {
      final taken = first ? outer.ifTrue : outer.ifFalse;
      final other = first ? outer.ifFalse : outer.ifTrue;
      if (_uses[taken] != 1) continue;
      if (ops[taken]
          case SelectI64(:final condition, :final ifTrue, :final ifFalse)?
          when !alters(ifTrue) && !alters(ifFalse)) {
        final any = _equal(other, ifTrue);
        if (!any && !_equal(other, ifFalse)) continue;
        return _Nested(
          taken,
          _Tests(left, condition, any: any, negated: (holds == first) == any),
          ifTrue,
          ifFalse,
        );
      }
    }
    return null;
  }

  void _unuse(ValueId v) => _uses.update(v, (n) => n - 1);

  bool _equal(ValueId x, ValueId y) =>
      x == y || _constants.containsKey(x) && _constants[x] == _constants[y];

  void _replace(
    List<BasicBlock<WordOp>> chain,
    List<_Step> steps,
    List<bool> results,
    Edge wanted,
    Edge other,
  ) {
    final definitions = [
      for (final b in chain)
        for (final (id, op) in b.definitions)
          // The negation of a test, which nothing asks for now.
          if (op is! Comparison ||
              _uses[id] != 1 ||
              id != (b.end as Branch).condition ||
              steps.any((s) => s.condition == id))
            (id, op),
    ];
    ValueId add(WordOp op) => _define(definitions, op);
    ValueId outside(ValueId v) => switch (_constants[v]) {
      final bits? => add(ConstI64(bits)),
      null => v,
    };
    var condition = steps.last.condition;
    for (var i = steps.length - 2; i >= 0; i--) {
      condition = add(
        JoinedTest(
          steps[i].condition,
          condition,
          any: results[i],
          negated: steps[i].when != results[i],
        ),
      );
    }
    final arguments = [
      for (final (i, a) in wanted.arguments.indexed)
        if (a == other.arguments[i])
          a
        else
          add(SelectI64(condition, outside(a), outside(other.arguments[i]))),
    ];
    arguments.forEach(_use);
    final first = chain.first;
    _blocks[first.id] = first.changed(
      definitions: definitions,
      end: Jump(Edge(wanted.block, arguments)),
    );
    _entries.update(wanted.block, (n) => n + 1);
    first.end.edges.forEach(_leave);
  }

  /// Takes back one way into a block, and the block with the last one.
  void _leave(Edge edge) {
    final id = edge.block;
    if (_entries.update(id, (n) => n - 1) > 0) return;
    _blocks.remove(id)?.end.edges.forEach(_leave);
  }
}
