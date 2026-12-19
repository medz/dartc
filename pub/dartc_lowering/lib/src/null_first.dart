part of '../dartc_lowering.dart';

/// A header whose continuing edge enters a block that only tests one of the
/// header's references for null, and that block leaves through the header's
/// own exit edge, makes two tests that commute: neither has an effect, and
/// either way the loop leaves with the same arguments. When each trip loads
/// the next reference from the current one, the null test goes first, so a
/// predicted trip, whose reference is known not to be null enters at the other
/// test. Nothing outside the loop reads the header's values, which the
/// other test now receives as its own parameters, and the loop leaves only
/// through the shared exit. Each rewrite makes one more header a null test,
/// which never matches again, so the search ends.
MirFunction _testReferencesFirst(MirFunction f) {
  final blocks = f.indexBlocks(), ops = f.indexDefinitions();
  for (final header in f.blocks) {
    if (_referenceFirst(f, blocks, ops, header) case final rewritten?) {
      return _testReferencesFirst(rewritten);
    }
  }
  return f;
}

MirFunction? _referenceFirst(
  MirFunction f,
  Map<BlockId, BasicBlock<MirOp>> blocks,
  Map<ValueId, MirOp> ops,
  BasicBlock<MirOp> header,
) {
  if (header.end case Branch(:final yes, :final no)
      when _nullTest(header) == null && yes.block != no.block) {
    for (final (into, exit) in [(yes, no), (no, yes)]) {
      final test = blocks[into.block]!;
      if (test.parameters.isNotEmpty) continue;
      if (_nullTest(test) case (final p, final leaves, final body)
          when header.parameters.contains(p) && _sameEdge(leaves, exit)) {
        final loop = _loopOf(f, header.id, test.id);
        if (loop != null && _swappable(f, loop, header, test, exit, p, ops)) {
          return _swap(f, loop, header, test, exit, body, p);
        }
      }
    }
  }
  return null;
}

/// The reference a block only tests for null, with the edge it takes when
/// that reference is null and the other edge.
(ValueId, Edge, Edge)? _nullTest(BasicBlock<MirOp> block) {
  final ops = {for (final (id, op) in block.definitions) id: op};
  if (!ops.values.every(_pureWord)) return null;
  if (block.end case Branch(:final condition, :final yes, :final no)) {
    if (ops[condition] case IsNull(:final value)) return (value, yes, no);
    if (ops[condition] case WordEquals(:final left, :final right)) {
      if ((ops[left], ops[right]) case (
        IsNull(:final value),
        IntLiteral(value: 0),
      )) {
        return (value, no, yes);
      }
    }
  }
  return null;
}

bool _sameEdge(Edge a, Edge b) =>
    a.block == b.block &&
    a.arguments.length == b.arguments.length &&
    [for (final (i, v) in a.arguments.indexed) v == b.arguments[i]]
        .every((same) => same);

/// The header and the blocks [test] reaches that lead back to it, each
/// passing the header at most at its end, or null when none leads back.
Set<BlockId>? _loopOf(MirFunction f, BlockId header, BlockId test) {
  final blocks = f.indexBlocks(), incoming = <BlockId, List<BlockId>>{};
  for (final b in f.blocks) {
    for (final e in b.end.edges) {
      (incoming[e.block] ??= []).add(b.id);
    }
  }
  Set<BlockId> walk(BlockId from, Iterable<BlockId> Function(BlockId) next) {
    final seen = <BlockId>{};
    final pending = [from];
    while (pending.isNotEmpty) {
      final b = pending.removeLast();
      if (b != header && seen.add(b)) pending.addAll(next(b));
    }
    return seen;
  }

  final ahead = walk(test, (b) => blocks[b]!.end.edges.map((e) => e.block));
  final behind = {
    for (final latch in incoming[header] ?? const <BlockId>[])
      ...walk(latch, (b) => incoming[b] ?? const []),
  };
  final body = ahead.intersection(behind);
  return body.isEmpty ? null : {header, ...body};
}

/// Only the header enters [test], the loop leaves only through [exit],
/// nothing outside reads what the header defines, and each trip loads the
/// next reference from the one [test] checks. What is read outside of the
/// header's parameters passes through the exit, which only the two tests
/// enter.
bool _swappable(
  MirFunction f,
  Set<BlockId> loop,
  BasicBlock<MirOp> header,
  BasicBlock<MirOp> test,
  Edge exit,
  ValueId p,
  Map<ValueId, MirOp> ops,
) {
  if (loop.contains(exit.block) || !loop.contains(test.id)) return false;
  final defined = [for (final d in header.definitions) d.$1];
  if (exit.arguments.any(defined.contains) ||
      !header.definitions.every((d) => _pureWord(d.$2))) {
    return false;
  }
  var outside = false;
  final tested = {for (final d in test.definitions) d.$1};
  final at = header.parameters.indexOf(p);
  var loads = false;
  for (final b in f.blocks) {
    final reads = [
      for (final (_, op) in b.definitions) ...mirInputs(op),
      ...b.end.inputs,
    ];
    // The test's definitions decide its branch and are dropped by the swap.
    final reached = b.id == test.id
        ? [for (final e in b.end.edges) ...e.arguments]
        : reads;
    if (reached.any(tested.contains)) return false;
    // The header and test enter the body; anything else enters only the header.
    if (b.end.edges.any(
      (e) =>
          e.block == test.id && b.id != header.id ||
          e.block != header.id &&
              loop.contains(e.block) &&
              !loop.contains(b.id),
    )) {
      return false;
    }
    if (!loop.contains(b.id)) {
      if (reads.any(defined.contains)) return false;
      outside |= reads.any(header.parameters.contains);
      continue;
    }
    if (b.id == header.id || b.id == test.id) continue;
    for (final e in b.end.edges) {
      if (!loop.contains(e.block)) return false;
      if (e.block != header.id) continue;
      if (ops[e.arguments[at]] case ReadField(:final receiver, reference: true)
          when receiver == p) {
        loads = true;
      }
    }
  }
  // The exit then receives what it reads from either test.
  final entries = [
    for (final b in f.blocks)
      for (final e in b.end.edges)
        if (e.block == exit.block) b.id,
  ];
  return loads &&
      (!outside ||
          entries.length == 2 &&
              entries.contains(header.id) &&
              entries.contains(test.id));
}

/// Computes a word without an effect or a failure.
bool _pureWord(MirOp op) =>
    op is IntLiteral ||
    op is NullLiteral ||
    op is IsNull ||
    op is WordEquals ||
    op is IntLess ||
    op is IntAdd ||
    op is IntSubtract;

MirFunction _swap(
  MirFunction f,
  Set<BlockId> loop,
  BasicBlock<MirOp> header,
  BasicBlock<MirOp> test,
  Edge exit,
  Edge body,
  ValueId p,
) {
  var next = f.valueLimit;
  final carried = {for (final v in header.parameters) v: ValueId(next++)};
  final isNull = ValueId(next++);
  ValueId inner(ValueId v) => carried[v] ?? v;
  final read = {
    for (final b in f.blocks)
      if (!loop.contains(b.id)) ...[
        for (final (_, op) in b.definitions) ...mirInputs(op),
        ...b.end.inputs,
      ],
  };
  final outside = [
    for (final v in header.parameters)
      if (read.contains(v)) v,
  ];
  final passed = {for (final v in outside) v: ValueId(next++)};
  ValueId after(ValueId v) => passed[v] ?? v;
  final leave = Edge(exit.block, [...exit.arguments, ...outside]);
  final Branch(:condition, :yes) = header.end as Branch;
  final counted = mapTransfer(
    yes.block == test.id
        ? Branch(condition, body, leave)
        : Branch(condition, leave, body),
    inner,
    (b) => b,
  );
  return f.withBlocks([
    for (final b in f.blocks)
      if (b.id == header.id)
        BasicBlock(
          b.id,
          b.parameters,
          [(isNull, IsNull(p))],
          Branch(isNull, leave, Edge(test.id, b.parameters)),
          cold: b.cold,
        )
      else if (b.id == test.id)
        BasicBlock(
          b.id,
          [for (final v in header.parameters) carried[v]!],
          [
            for (final (id, op) in header.definitions)
              (id, mapMirInputs(op, inner)),
          ],
          counted,
          cold: b.cold,
        )
      else if (loop.contains(b.id))
        BasicBlock(
          b.id,
          b.parameters,
          [for (final (id, op) in b.definitions) (id, mapMirInputs(op, inner))],
          mapTransfer(b.end, inner, (b) => b),
          cold: b.cold,
        )
      else
        BasicBlock(
          b.id,
          [...b.parameters, if (b.id == exit.block) ...passed.values],
          [for (final (id, op) in b.definitions) (id, mapMirInputs(op, after))],
          mapTransfer(b.end, after, (b) => b),
          cold: b.cold,
        ),
  ]);
}
