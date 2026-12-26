part of '../dartc_lowering.dart';

/// A branch that only asks for the class of a general value. It leads to
/// [integer], [boolean] and [absent] for the classes that no object has.
final class const _TagBranch({
  /// Where the class is read, and what the block computes from it alone.
  required final int at,
  required final ValueTag read,
  required final ValueId tag,
  required final List<(ValueId, MirOp)> tail,
  required final Branch end,
  required final Edge integer,
  required final Edge boolean,
  required final Edge absent,
});

extension on _Lowering {
  /// How often each value of the function is read.
  Int32List _countUses() {
    final uses = Int32List(function.valueLimit);
    for (final b in function.blocks) {
      for (final (_, op) in b.definitions) {
        for (final v in op.inputs) {
          uses[v.index]++;
        }
      }
      for (final v in b.end.inputs) {
        uses[v.index]++;
      }
    }
    return uses;
  }

  /// The branch at the end of [block], if nothing but it needs the class it
  /// asks for. Its answers for null, a bool and an int are known here.
  _TagBranch? _tagBranch(BasicBlock<MirOp> block, Map<int, int> regions) {
    final end = block.end;
    if (end is! Branch || end.yes.block == end.no.block) return null;
    final MirOp? test = _sources[end.condition];
    if (test is! BinaryWord && test is! ValueTag) return null;
    final definitions = block.definitions;
    final at = definitions.lastIndexWhere((d) => d.$2 is ValueTag);
    if (at < 0 || regions.values.any((last) => last >= at)) return null;
    final (tag, read as ValueTag) = definitions[at];
    final ways = [read.tags.integer, read.tags.boolean, read.tags.none];
    final values = {tag: ways}, tail = <(ValueId, MirOp)>[];
    for (final (id, op) in definitions.skip(at + 1)) {
      if (op is IntLiteral) continue;
      if (op is! BinaryWord) return null;
      final left = values[op.left], right = values[op.right];
      final a = _knownNumber(op.left), b = _knownNumber(op.right);
      if ((left == null && a == null) || (right == null && b == null)) {
        return null;
      }
      final computed = [
        for (var i = 0; i < ways.length; i++)
          ?_answer(op, left?[i] ?? a!, right?[i] ?? b!),
      ];
      if (computed.length != ways.length) return null;
      values[id] = computed;
      tail.add((id, op));
    }
    final answers = values[end.condition];
    if (answers == null || !_onlyWithin(values.keys, tail)) return null;
    if (_fieldChoice(end) != null) return null;
    final [integer, boolean, absent] = [
      for (final a in answers) a == 0 ? end.no : end.yes,
    ];
    return _TagBranch(
      at: at,
      read: read,
      tag: tag,
      tail: tail,
      end: end,
      integer: integer,
      boolean: boolean,
      absent: absent,
    );
  }

  /// Whether the branch and [tail] are all that reads [values].
  bool _onlyWithin(Iterable<ValueId> values, List<(ValueId, MirOp)> tail) {
    final reads = <ValueId, int>{};
    for (final (_, op) in tail) {
      for (final v in op.inputs) {
        reads[v] = (reads[v] ?? 0) + 1;
      }
    }
    final last = values.last;
    reads[last] = (reads[last] ?? 0) + 1;
    return values.every((v) => _uses[v.index] == (reads[v] ?? 0));
  }

  static int? _answer(BinaryWord op, int a, int b) => switch (op) {
    IntAdd() => a + b,
    IntSubtract() => a - b,
    IntAnd() => a & b,
    WordEquals() => a == b ? 1 : 0,
    IntLess() => a < b ? 1 : 0,
    IntBelow() =>
      a.isNegative == b.isNegative ? (a < b ? 1 : 0) : (b < 0 ? 1 : 0),
    _ => null,
  };

  /// Null and the scalars go straight to where they lead, and only an object
  /// has its header read. An int comes first where a bool leads elsewhere.
  void _branchOnTag(_TagBranch branch) {
    final _TagBranch(:read, :end, :integer, :boolean, :absent) = branch;
    final value = read.value;
    final word = _unboxedAfter(branch), small = _label();
    void unless(ValueId condition, Edge edge) {
      final next = _label();
      _split(Branch(condition, edge, Edge(next)), next, const []);
    }

    if (integer != boolean) {
      unless(
        _add(AndI64(value, _number(1))),
        word == null ? integer : Edge(small),
      );
    }
    if (!read.present) {
      final present = _label();
      _split(Branch(value, Edge(present), absent), present, const []);
    }
    unless(_add(AndI64(value, _number(7))), boolean);
    _definitions.add((branch.tag, LoadWord(value, heapFormat.tagWidth)));
    for (final (id, op) in branch.tail) {
      final word = _operation(id, op);
      if (word != null) _definitions.add((id, word));
    }
    if (word == null) return _end(end);
    final large = _label();
    _split(Branch(end.condition, Edge(large), end.no), large, const []);
    _unboxed[end.yes.block] = word;
    Transfer entering(ValueId word) =>
        Jump(Edge(end.yes.block, [...end.yes.arguments, word]));
    final boxed = _add(LoadWord(value, .word, heapFormat.offsetOf(0)));
    _split(entering(boxed), small, const []);
    _end(entering(_add(ShiftRightI64(value, 1, signed: true))));
  }

  /// The int that the block behind [branch] takes out of the value, if only
  /// an int leads there. Each way in then brings it, and the block need not
  /// ask again how the int is kept.
  ValueId? _unboxedAfter(_TagBranch branch) {
    final _TagBranch(:read, :end, :tag) = branch;
    final yes = _sourceBlocks[end.yes.block]!;
    if (_entries[yes.id] != 1) return null;
    final asked = switch (_sources[end.condition]) {
      WordEquals(:final left, :final right) when left == tag => right,
      WordEquals(:final left, :final right) when right == tag => left,
      _ => null,
    };
    if (asked == null || _knownNumber(asked) != read.tags.integer) return null;
    for (final (id, op) in yes.definitions) {
      if (op case FromGeneral(:final value, to: .integer)
          when value == read.value) {
        return id;
      }
    }
    return null;
  }
}
