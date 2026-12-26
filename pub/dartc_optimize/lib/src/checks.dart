part of '../dartc_optimize.dart';

/// Makes one test of those that the program makes in a row of an index and of
/// others behind it at equal distances, such as in a loop that takes eight
/// elements on each trip. Nothing between them can be seen from outside, so if
/// the last one is in range, all are, and otherwise the first one that is not
/// can be computed where the program fails.
MirFunction _checkAtOnce(MirFunction body) {
  final lengths = <ValueId>{};
  bool isRow((ValueId, MirOp) definition) => switch (definition.$2) {
    IntBelow(:final right) => !lengths.add(right),
    _ => false,
  };
  if (!body.blocks.any((b) => b.definitions.any(isRow))) return body;
  final checks = _Checks(body);
  body.blocks.forEach(checks.join);
  if (checks.changed.isEmpty) return body;
  final blocks = [for (final b in body.blocks) checks.changed[b.id] ?? b];
  return _numberValues(_joinPaths(body.withBlocks(_reachable(blocks))));
}

/// A test at the end of a block that an index is below a length. The index is
/// the offset from the base, or a number itself.
typedef _Check = ({
  ValueId? base,
  int offset,
  ValueId index,
  ValueId length,
  Edge passes,
  BasicBlock<MirOp> fails,
});

final class _Checks(final MirFunction _body) {
  late final _graph = _LoopGraph(_body);
  late final _ranges = _Ranges(_body);
  late var _next = _body.valueLimit;
  final changed = <BlockId, BasicBlock<MirOp>>{};

  void join(BasicBlock<MirOp> block) {
    if (block.cold || changed.containsKey(block.id)) return;
    final first = _checkOf(block);
    if (first == null) return;
    final joined = <BasicBlock<MirOp>>[];
    var last = first, step = 0;
    for (
      var b = _graph.blocks[first.passes.block]!;
      _follows(b) && !changed.containsKey(b.id);
      b = _graph.blocks[b.end.edges.first.block]!
    ) {
      if (b.end is Jump) continue;
      final next = _checkOf(b);
      if (next == null ||
          next.base != first.base ||
          next.length != first.length) {
        break;
      }
      final distance = next.offset - last.offset;
      if (step == 0 && distance > 0 && distance & (distance - 1) == 0) {
        step = distance;
      }
      if (distance != step ||
          next.offset - first.offset > _low ||
          !_failAlike(first, next)) {
        break;
      }
      joined.add(b);
      last = next;
    }
    if (joined.isEmpty ||
        !_ranges._natural(first.index, _Point(block.id, .end))) {
      return;
    }
    final own = [...block.definitions];
    final by = _define(own, IntLiteral(last.offset - first.offset));
    final top = _define(own, IntAdd(first.index, by));
    changed[block.id] = block.changed(
      definitions: own,
      end: Branch(
        _define(own, IntBelow(top, first.length)),
        first.passes,
        Edge(first.fails.id),
      ),
    );
    changed[first.fails.id] = _failing(first, step);
    for (final b in joined) {
      changed[b.id] = b.changed(end: Jump(b.end.edges.first));
    }
  }

  /// Fails with the first index from that of [first] on, in steps of [step],
  /// that is not below the length.
  BasicBlock<MirOp> _failing(_Check first, int step) {
    final _Check(:index, :length, :fails) = first;
    final own = <(ValueId, MirOp)>[];
    ValueId number(int n) => _define(own, IntLiteral(n));
    final left = _define(own, IntSubtract(length, index));
    final isBelow = _define(own, IntLess(number(0), left));
    final ahead = _define(own, IntMultiply(left, isBelow));
    final beyond = _define(own, IntAdd(ahead, number(step - 1)));
    final whole = _define(own, IntAnd(beyond, number(-step)));
    final found = _define(own, IntAdd(index, whole));
    return fails.changed(
      definitions: [
        ...own,
        for (final (v, op) in fails.definitions)
          (v, op.withInputs((v) => v == index ? found : v)),
      ],
    );
  }

  ValueId _define(List<(ValueId, MirOp)> definitions, MirOp op) {
    final id = ValueId(_next++);
    definitions.add((id, op));
    return id;
  }

  /// Whether only the test before leads to [b], which does nothing that could
  /// be seen before its end.
  bool _follows(BasicBlock<MirOp> b) =>
      _graph.incoming.count(b.id) == 1 &&
      b.parameters.isEmpty &&
      b.definitions.every((d) => !d.$2.effects.calls && _repeats(d.$2)) &&
      (b.end is Jump || b.end is Branch);

  _Check? _checkOf(BasicBlock<MirOp> block) {
    if (block.end case Branch(:final condition, :final yes, :final no)) {
      final fails = _graph.blocks[no.block]!;
      if (_graph.ops[condition] case IntBelow(left: final index, :final right)
          when fails.cold &&
              fails.end is Return &&
              fails.parameters.isEmpty &&
              _graph.incoming.count(fails.id) == 1) {
        final (base, offset) = switch (_ranges._literal(index)) {
          final n? => (null, n),
          null => _ranges._moved(index) ?? (index, 0),
        };
        return (
          base: base,
          offset: offset,
          index: index,
          length: right,
          passes: yes,
          fails: fails,
        );
      }
    }
    return null;
  }

  /// Whether both do the same with their index and otherwise with the same.
  static bool _failAlike(_Check a, _Check b) {
    final own = a.fails.definitions, others = b.fails.definitions;
    if (own.length != others.length) return false;
    final names = {a.index: b.index};
    for (final (i, (v, op)) in own.indexed) {
      final (other, same) = others[i];
      bool isSame((int, ValueId) input) =>
          (names[input.$2] ?? input.$2) == same.inputs[input.$1];
      if (op.form != same.form || !op.inputs.indexed.every(isSame)) {
        return false;
      }
      names[v] = other;
    }
    return true;
  }
}

/// Whether [body] has a test or a quotient that something else can decide. One
/// that asks for the class of an object needs another one of that object.
bool _comparesAgain(MirFunction body) {
  final asked = <ValueId>{};
  for (final b in body.blocks) {
    for (final (_, op) in b.definitions) {
      if (op is IntLess || op is IntQuotient || op is IntModulo) return true;
      if (op is! IntBelow) continue;
      final tag = switch (body.operations[op.left]) {
        IntSubtract(:final left) || IntAdd(:final left) => left,
        _ => op.left,
      };
      final isTag = switch (body.operations[tag]) {
        ClassTag() || ValueTag() => true,
        _ => false,
      };
      if (!isTag || !asked.add(tag)) return true;
    }
  }
  return false;
}

extension _Steps on _Ranges {
  bool _isNotZero(ValueId v, _Point at) =>
      _atLeast(v, null, 1, at) ||
      _atMost(v, null, -1, at) ||
      (_others[v]?.at(at) ?? const <ValueId>[]).any((o) => _literal(o) == 0);

  /// A number that moves in steps, such as by 8 from 0, stays a whole step
  /// below a limit that it is below.
  void _stopAt(ValueId v, _Point point, ValueId limit) {
    if (_literal(limit) case final n? when n != _least) {
      final step = _stepOf(v);
      if (step > 1) _bound(_upper, v, point, null, (n - 1) & -step);
    }
  }

  /// A power of two that [v] is a multiple of, whatever leads to it.
  int _stepOf(ValueId v) {
    final seen = {v}, open = [v];
    var bits = 0;
    while (open.isNotEmpty && bits.isEven) {
      final v = open.removeLast(), op = _graph.ops[v];
      if (op is IntLiteral) {
        bits |= op.value;
      } else if (op is IntAdd || op == null && !_body.parameters.contains(v)) {
        open.addAll((op?.inputs ?? _graph.arguments[v]!).where(seen.add));
      } else {
        bits |= 1;
      }
    }
    return bits & -bits;
  }
}
