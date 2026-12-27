part of '../dartc_lowering.dart';

typedef _Fold = ({Transfer end, List<(ValueId, WordOp)> selects});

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
    if (_wordUses[key.index] != values.length ||
        replaced.any((v) => _wordUses[v.index] > 1)) {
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
        selects: [(result, SelectI64(condition, yes, no))],
      );
    }
    return null;
  }

  /// Whether both this arm and its alternative can run on every path. Two
  /// steps of arithmetic take less time than a mispredicted branch. A shift
  /// is one step, but a division that needs the divider is not. A step of
  /// doubles from a word that a loop [carried] counts twice, since the next
  /// trip waits for it.
  bool _evaluable(
    BasicBlock<WordOp> arm,
    Map<ValueId, int> constants,
    Set<ValueId> carried,
  ) {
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
        case SignedI64ToF64() || BinaryF64(operation: != .divide):
          steps += op.inputs.any(carried.contains) ? 2 : 1;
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

  /// The words that loops take from one trip to the next.
  Set<ValueId> _carried() {
    final headers = {
      for (final b in _blocks)
        for (final edge in b.end.edges)
          if (edge.block.index <= b.id.index) edge.block,
    };
    return {
      for (final b in _blocks)
        if (headers.contains(b.id)) ...b.parameters,
    };
  }

  /// Fold only private arms with total word operations. A load, call,
  /// store or second entry ends the fold.
  Iterable<BasicBlock<WordOp>> _choices() {
    final returns = _shareEpilogue;
    final parents = <BlockId, int>{};
    final constants = <ValueId, int>{};
    final carried = _carried();
    final arithmetic = <ValueId, bool>{};
    for (final b in _blocks) {
      for (final edge in b.end.edges) {
        parents[edge.block] = (parents[edge.block] ?? 0) + 1;
      }
      for (final (id, op) in b.definitions) {
        if (op case ConstI64(:final bits)) constants[id] = bits;
        if (_isFloating(op) case final floating?) arithmetic[id] = floating;
      }
    }
    final blocks = <BlockId, BasicBlock<WordOp>>{};
    final folded = <BlockId, _Fold>{};
    final absorbed = <BlockId>{};
    Edge? through(Edge edge) {
      final b = blocks[edge.block];
      if (b == null ||
          b.cold ||
          b.parameters.isNotEmpty ||
          parents[b.id] != 1 ||
          !_evaluable(b, constants, carried)) {
        return null;
      }
      return switch (folded[b.id]?.end ?? b.end) {
        Jump(:final edge) => edge,
        _ => null,
      };
    }

    // A choice between a result of integer and one of floating-point arithmetic
    // waits for both and for a move between the registers. In a loop that
    // carries the choice, each trip would wait for the last one.
    bool isMixed(Edge a, Edge b) => a.arguments.indexed.any((argument) {
      final x = arithmetic[argument.$2],
          y = arithmetic[b.arguments[argument.$1]];
      return x != null && y != null && x != y;
    });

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
        final a = through(yes), c = through(no);
        for (final (x, y) in [(yes, no), (a, no), (yes, c), (a, c)]) {
          if (x == null || y == null || x.block != y.block) continue;
          if (isMixed(x, y) || _differInLanes(x, y)) continue;
          if (x != yes) absorbed.add(yes.block);
          if (y != no) absorbed.add(no.block);
          folded[b.id] = _chosen(condition, x, y);
          break;
        }
      }
    }
    return [
      for (final b in _blocks)
        if (!absorbed.contains(b.id))
          _balance(_flattenChoice(b, blocks, folded, absorbed)),
    ];
  }

  _Fold _chosen(ValueId condition, Edge yes, Edge no) {
    final selects = <(ValueId, WordOp)>[];
    ValueId choose(ValueId a, ValueId b) {
      if (a == b) return a;
      final value = _fresh();
      selects.add((value, SelectI64(condition, a, b)));
      return value;
    }

    return (
      end: Jump(
        Edge(yes.block, [
          for (final (i, a) in yes.arguments.indexed)
            choose(a, no.arguments[i]),
        ]),
      ),
      selects: selects,
    );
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
        defs.addAll(folded[b.id]!.selects);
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
