part of '../dartc_lowering.dart';

typedef _Fold = ({Transfer end, (ValueId, WordOp) select});

extension on _Lowering {
  // A dense chain of equality tests enumerates all but one combination
  // of the masked bits. Test one bit per level instead. Siblings then
  // run independently, with the same number of selects and no table.
  BasicBlock<WordOp> _balance(BasicBlock<WordOp> b) {
    final last = b.definitions.lastOrNull;
    if (last == null || last.$2 is! SelectI64) return b;
    final ops = {for (final (v, op) in b.definitions) v: op};
    final first = ops[(last.$2 as SelectI64).condition];
    if (first is! EqualI64) return b;
    final key = first.left;
    final masked = ops[key];
    if (masked is! AndI64) return b;
    final mask = ops[masked.right];
    if (mask is! ConstI64 || mask.bits <= 0) return b;
    final values = <int, ValueId>{};
    final replaced = <ValueId>{};
    var other = last.$1;
    while (true) {
      final select = ops[other];
      if (select is! SelectI64) break;
      final SelectI64(:condition, :ifTrue, :ifFalse) = select;
      final test = ops[condition];
      if (test is! EqualI64 || test.left != key) break;
      final k = ops[test.right];
      if (k is! ConstI64 ||
          k.bits & mask.bits != k.bits ||
          values.containsKey(k.bits)) {
        return b;
      }
      replaced.addAll([other, condition]);
      values[k.bits] = ifTrue;
      other = ifFalse;
    }
    if (values.length < 3) return b;
    var size = 1;
    for (var bits = mask.bits; bits != 0; bits &= bits - 1) {
      size *= 2;
      if (size > values.length + 1) return b;
    }
    if (size != values.length + 1) return b;
    // Keep shared temporaries. Each select created by the fold has
    // a single consumer and no place in the original use counts.
    if (_wordUses[key] != values.length ||
        replaced.any((v) => (_wordUses[v] ?? 1) != 1)) {
      return b;
    }
    replaced.add(key);
    final defs = [
      for (final d in b.definitions)
        if (!replaced.contains(d.$1)) d,
    ];
    ValueId emit(WordOp op) {
      final id = _fresh();
      defs.add((id, op));
      return id;
    }

    final zero = emit(ConstI64(0));
    ValueId choose(int bits, int base) {
      if (bits == 0) return values[base] ?? other;
      final bit = bits & -bits;
      final left = choose(bits ^ bit, base);
      final right = choose(bits ^ bit, base | bit);
      final test = emit(AndI64(masked.left, emit(ConstI64(bit))));
      final id = bits == mask.bits ? last.$1 : _fresh();
      defs.add((id, SelectI64(emit(EqualI64(test, zero)), left, right)));
      return id;
    }

    choose(mask.bits, 0);
    return b.changed(definitions: defs);
  }

  // When a hot call requires a frame, a second return also needs a
  // restore or a branch to the shared epilogue. A leaf can return its
  // exceptional constant directly without evaluating the normal arm.
  bool get _shareEpilogue =>
      !function.signature.returnsDouble &&
      !function.signature.returnsReference &&
      _blocks.any((b) => b.cold && b.end is Return) &&
      _blocks.any((b) => !b.cold && b.definitions.any((d) => d.$2 is CallOp));

  _Fold? _returnChoice(
    ValueId condition,
    BasicBlock<WordOp>? a,
    BasicBlock<WordOp>? b,
    Map<BlockId, int> parents,
  ) {
    bool constant(BasicBlock<WordOp> arm) =>
        arm.cold && arm.definitions.singleOrNull?.$2 is ConstI64;
    bool private(BasicBlock<WordOp> arm) =>
        arm.parameters.isEmpty &&
        parents[arm.id] == 1 &&
        arm.definitions.every(
          (d) => switch (d.$2) {
            ConstI64() || AddI64() || SubI64() || MulI64() || AndI64() => true,
            _ => false,
          },
        );
    if (a == null ||
        b == null ||
        !constant(a) && !constant(b) ||
        !private(a) ||
        !private(b)) {
      return null;
    }
    if ((a.end, b.end) case (
      Return(value: final yes, rest: []),
      Return(value: final no, rest: []),
    )) {
      final result = _fresh();
      return (
        end: Return(result),
        select: (result, SelectI64(condition, yes, no)),
      );
    }
    return null;
  }

  /// The joins whose only parameter goes on to the next iteration as it is. The
  /// decision there can run in parallel with the arithmetic of this one.
  Set<BlockId> get _carriedJoins {
    final sources = <ValueId, List<ValueId>>{};
    final pending = <ValueId>[];
    final parameters = {for (final b in _blocks) b.id: b.parameters};
    for (final b in _blocks) {
      for (final edge in b.end.edges) {
        if (edge.block.index <= b.id.index) pending.addAll(edge.arguments);
        for (final (i, p) in parameters[edge.block]!.indexed) {
          (sources[p] ??= []).add(edge.arguments[i]);
        }
      }
    }
    final carried = <ValueId>{};
    while (pending.isNotEmpty) {
      final v = pending.removeLast();
      if (carried.add(v)) pending.addAll(sources[v] ?? const []);
    }
    return {
      for (final b in _blocks)
        if (b.parameters case [final p] when carried.contains(p)) b.id,
    };
  }

  /// Whether both this arm and its alternative can run on every path. Two
  /// steps of arithmetic take less time than a mispredicted branch. A shift
  /// is one step, but a division that needs the divider is not.
  bool _evaluable(BasicBlock<WordOp> arm, Map<ValueId, int> constants) {
    var steps = 0;
    for (final (_, op) in arm.definitions) {
      switch (op) {
        case ConstI64() || CompareI64() || SelectI64():
          break;
        case AddI64() ||
            SubI64() ||
            AndI64() ||
            OrI64() ||
            XorI64() ||
            ShiftLeftI64() ||
            ShiftRightI64():
          steps++;
        case MulI64(:final right) when constants.containsKey(right):
          steps++;
        case UnsignedDivideI64(:final right)
            when _isPowerOfTwo(constants[right]):
          steps++;
        default:
          return false;
      }
    }
    return steps <= 2;
  }

  bool _isPowerOfTwo(int? n) => n != null && n > 0 && n & (n - 1) == 0;

  /// Fold only private arms with total word operations. A load, call,
  /// store or second entry ends the fold.
  Iterable<BasicBlock<WordOp>> _carriedChoices() {
    final joins = _carriedJoins;
    final returns = _shareEpilogue;
    if (joins.isEmpty && !returns) return _blocks;
    final parents = <BlockId, int>{};
    final constants = <ValueId, int>{};
    for (final b in _blocks) {
      for (final edge in b.end.edges) {
        parents[edge.block] = (parents[edge.block] ?? 0) + 1;
      }
      for (final (id, op) in b.definitions) {
        if (op case ConstI64(:final bits)) constants[id] = bits;
      }
    }
    final blocks = <BlockId, BasicBlock<WordOp>>{};
    final folded = <BlockId, _Fold>{};
    final absorbed = <BlockId>{};
    Edge? arm(Edge edge) {
      if (joins.contains(edge.block)) return edge;
      final b = blocks[edge.block];
      if (b == null ||
          b.parameters.isNotEmpty ||
          parents[b.id] != 1 ||
          !_evaluable(b, constants)) {
        return null;
      }
      return switch (b.end) {
        Jump(edge: final target) when joins.contains(target.block) => target,
        _ => switch (folded[b.id]?.end) {
          Jump(:final edge) => edge,
          _ => null,
        },
      };
    }

    // Visit inner arms before their unique predecessor.
    for (final b in _blocks.reversed) {
      blocks[b.id] = b;
      if (b.end case Branch(:final condition, :final yes, :final no)) {
        if (returns) {
          final choice = _returnChoice(
            condition,
            blocks[yes.block],
            blocks[no.block],
            parents,
          );
          if (choice != null) {
            absorbed.addAll([yes.block, no.block]);
            folded[b.id] = choice;
            continue;
          }
        }
        final a = arm(yes), c = arm(no);
        if (a == null || c == null || a.block != c.block) continue;
        final value = _fresh();
        if (a != yes) absorbed.add(yes.block);
        if (c != no) absorbed.add(no.block);
        folded[b.id] = (
          end: Jump(Edge(a.block, [value])),
          select: (
            value,
            SelectI64(condition, a.arguments.single, c.arguments.single),
          ),
        );
      }
    }
    return [
      for (final b in _blocks)
        if (!absorbed.contains(b.id))
          _balance(_flattenChoice(b, blocks, folded, absorbed)),
    ];
  }

  // Emit each private subtree once, with both inputs before their select.
  // An explicit stack also handles long, one-sided chains of comparisons.
  BasicBlock<WordOp> _flattenChoice(
    BasicBlock<WordOp> root,
    Map<BlockId, BasicBlock<WordOp>> blocks,
    Map<BlockId, _Fold> folded,
    Set<BlockId> absorbed,
  ) {
    final fold = folded[root.id];
    if (fold == null) return root;
    final defs = <(ValueId, WordOp)>[];
    final stack = [(root, false)];
    while (stack.isNotEmpty) {
      final (b, done) = stack.removeLast();
      if (done) {
        defs.add(folded[b.id]!.select);
        continue;
      }
      defs.addAll(b.definitions);
      if (!folded.containsKey(b.id)) continue;
      final branch = b.end as Branch;
      stack.add((b, true));
      for (final edge in [branch.no, branch.yes]) {
        if (absorbed.contains(edge.block)) {
          stack.add((blocks[edge.block]!, false));
        }
      }
    }
    return root.changed(definitions: defs, end: fold.end);
  }
}
