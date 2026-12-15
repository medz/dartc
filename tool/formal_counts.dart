part of 'formal.dart';

/// Recover the chain in the input using the original back edge. A
/// misplaced index or step in the result cannot move the expectation.
String _strideLoop(MirFunction before, BasicBlock<MirOp> fill) {
  final blocks = {for (final b in before.blocks) b.id: b};
  final (result, op) = fill.definitions.last;
  final start = (op as FillBits).start;
  final head = before.blocks.singleWhere((b) => b.parameters.contains(start));
  final last = (head.definitions.single.$2 as IntLess).left;
  final path = <int>[];
  final defs = <(ValueId, MirOp)>[];
  var edge = (head.end as Branch).no;
  while (edge.block != head.id) {
    final b = blocks[edge.block]!;
    if (path.contains(b.id.index)) throw StateError('Cyclic fill path');
    path.add(b.id.index);
    defs.addAll(b.definitions);
    edge = (b.end as Jump).edge;
  }
  final (v, literal) = defs.first;
  final (write, store) = defs[1];
  final (next, advance) = defs.last;
  final step = (advance as IntAdd).right;
  final moved = defs.where((d) => d.$1 == step).firstOrNull;
  final stride = moved == null
      ? 'none'
      : 'some ${(moved.$2 as IntLiteral).value}';
  final array = (store as WriteByte).list;
  return '⟨${head.id.index},$path,${fill.id.index},${last.index},${start.index},'
      '${array.index},${step.index},$stride,${(literal as IntLiteral).value},'
      '${v.index},${write.index},${next.index},${result.index}⟩';
}

MirFunction _checkFills(
  StringBuffer out,
  MirFunction f,
  String Function(MirOp) encode,
) {
  final target = fillBitRuns(f);
  verifyMir(target, .functionOptimization, const {});
  final sites = [
    for (final b in target.blocks)
      if (b.definitions.lastOrNull?.$2 is FillBits) _strideLoop(f, b),
  ];
  _rewrote(sites.length, 'binary fills');
  final range = IndexRanges.analyze(f).single;
  final run =
      'strides.check ${_leanSize(range)} ${_leanRanges(range)} ${_leanBlocks(f, encode)}';
  String check(String result) => '$run $result $sites';
  final actual = _leanBlocks(target, encode);
  out.writeln('example : ${check(actual)} = true := by decide +kernel');
  String bad(MirOp o) => o is FillBits
      ? encode(FillBits(o.list, o.start, o.last, o.start, o.bit))
      : encode(o);
  final shifted = _leanBlocks(target, bad);
  out.writeln('example : ${check(shifted)} = false := by decide +kernel');
  return target;
}

MirFunction _checkCounts(
  StringBuffer out,
  MirFunction f,
  String Function(MirOp) encode,
) {
  final target = countZeroSuffixes(f);
  verifyMir(target, .functionOptimization, const {});
  _rewrote(
    target.blocks
        .where((b) => b.definitions.firstOrNull?.$2 is CountZeroBytes)
        .length,
    'binary counts in ${f.declaration.name}',
  );
  final header = f.blocks.singleWhere(
    (b) => b.definitions.firstOrNull?.$2 is ScanBytes,
  );
  final (hit, find) = header.definitions.first;
  final scan = find as ScanBytes;
  final end = header.end as Branch;
  final last = (header.definitions.last.$2 as IntLess).left;
  final count = target.blocks.singleWhere(
    (b) => b.definitions.firstOrNull?.$2 is CountZeroBytes,
  );
  final gate = target.blocks.singleWhere(
    (b) => b.end is Branch && (b.end as Branch).yes.block == count.id,
  );
  final (id, op) = gate.definitions.single;
  final test = op as IntLess;
  final sum = header.parameters.singleWhere((v) => v != scan.start);
  final z = count.definitions.first.$1, total = count.definitions.last.$1;
  final site =
      '⟨${header.id.index},${gate.id.index},${count.id.index},'
      '${scan.start.index},${hit.index},${sum.index},${scan.list.index},'
      '${last.index},${scan.length.index},${test.left.index},${test.right.index},'
      '${id.index},${test.right != hit}⟩';
  final source = _leanBlocks(f, encode);
  final labels =
      '${end.condition.index} ${end.yes.block.index} ${z.index} ${total.index}';
  String check(String result) => 'counts.check $site $source $result $labels';
  out.writeln(
    'example : ${check(_leanBlocks(target, encode))} = true := by decide +kernel',
  );
  String wrong(MirOp o) => o is CountZeroBytes
      ? encode(CountZeroBytes(o.list, scan.start, o.length))
      : encode(o);
  out.writeln(
    'example : ${check(_leanBlocks(target, wrong))} = false := by decide +kernel',
  );
  return target;
}

/// Read the two masks and advance from the edges of the lowered dispatch.
/// Reversing the high and low masks can preserve the total bit count.
void _maskEdges(StringBuffer out, LirFunction f, bool one) {
  final defs = {
    for (final b in f.blocks)
      for (final (v, o) in b.definitions) v: o,
  };
  int value(ValueId v) => (defs[v] as ConstI64).bits;
  final seen = <int>{};
  for (final b in f.blocks) {
    if (b.end case Branch(:final condition, :final yes)
        when yes.arguments.length == 3) {
      final step = value((defs[condition] as EqualI64).right);
      final [lo, hi, advance] = yes.arguments.map(value).toList();
      final check = 'strides.masks $one $step ($lo) ($hi)';
      out.writeln('example : $check $advance = true := by decide +kernel');
      if (step == 3) {
        out.writeln('example : $check 16 = false := by decide +kernel');
        out.writeln(
          'example : strides.masks $one $step ($hi) ($lo) $advance = false := by decide +kernel',
        );
      }
      seen.add(step);
    }
  }
  if (seen.length != 4) throw StateError('Missing stride guards $seen');
}

void _bitTraces(StringBuffer out) {
  const count = (library: 'check', name: 'zeros');
  const fill = (library: 'check', name: 'flags');
  final m = _HeapTrace(4, false);
  m.code[count] = _countLir(count);
  final object = m.allocate(7, 160);
  final base = object + heapFormat.payload;
  final random = Random(364);
  final reads = <(int, int)>[], writes = <(int, int)>[];
  m.observeBytes = (owner, at, n) => reads.add((at - base, n));
  m.observeWrite = (at, n) => writes.add((at - base, n));
  for (final bit in [0, 1]) {
    for (final fixed in [false, true]) {
      final flags = _fillLir(fill, bit, fixed);
      m.code[fill] = flags;
      if (!fixed) _maskEdges(out, flags, bit == 1);
      for (final step in fixed ? [3] : [1, 2, 3, 4, 5, 17, (1 << 62) - 1]) {
        for (final rest in [15, 16, 17, 66]) {
          final start = random.nextInt(8), length = start + rest;
          final data = [for (var k = 0; k < length; k++) random.nextInt(2)];
          for (final (j, x) in data.indexed) {
            m.store(base + j, x, 1);
          }
          reads.clear();
          writes.clear();
          m.call(fill, [object, start, length - 1, if (!fixed) step]);
          final after = [for (var k = 0; k < length; k++) m.load(base + k, 1)];
          final check = 'strides.trace $data $after $start $step $bit $reads';
          out.writeln('example : $check $writes = true := by decide +kernel');
          if (step == 3 && rest == 16) {
            out.writeln(
              'example : $check ${writes.take(1).toList()} = false := by decide +kernel',
            );
          }
        }
      }
    }
  }
  for (final n in [0, 1, 7, 63, 64, 65, 127, 128, 129]) {
    final start = random.nextInt(8), length = start + n;
    final data = [for (var k = 0; k < length; k++) random.nextInt(2)];
    for (final (j, x) in data.indexed) {
      m.store(base + j, x, 1);
    }
    reads.clear();
    writes.clear();
    final result = m.call(count, [object, start, length]);
    if (writes.isNotEmpty) throw StateError('Suffix counter mutated its input');
    final check = 'counts.trace $data $start';
    out.writeln('example : $check $result $reads = true := by decide +kernel');
    if (n == 65) {
      out.writeln(
        'example : $check ${result + 1} $reads = false := by decide +kernel',
      );
      out.writeln(
        'example : $check $result ${[...reads, (length, 8)]} = false := by decide +kernel',
      );
    }
  }
}

LirFunction _fillLir(Declaration fill, int bit, bool fixed) {
  const v = ValueId.new;
  final f = MirFunction(fill, [
    BasicBlock(
      BlockId(0),
      [v(0), v(1), v(2), if (!fixed) v(3)],
      [
        if (fixed) (v(3), IntLiteral(3)),
        (v(4), FillBits(v(0), v(1), v(2), v(3), bit)),
      ],
      Return(v(1)),
    ),
  ], signature: const CallSignature(references: {0})).lower();
  verifyLir(f, const {});
  return f;
}

LirFunction _countLir(Declaration count) {
  const v = ValueId.new;
  final f = MirFunction(count, [
    BasicBlock(
      BlockId(0),
      [v(0), v(1), v(2)],
      [(v(3), CountZeroBytes(v(0), v(1), v(2)))],
      Return(v(3)),
    ),
  ], signature: const CallSignature(references: {0})).lower();
  verifyLir(f, const {});
  return f;
}
