part of 'formal.dart';

// Recover the recurrence and the list from the unmodified fill. The
// output supplies no input labels, offsets, constants or strides.
void _productRows(
  StringBuffer out,
  MirFunction before,
  MirFunction counted,
  MirFunction target,
  String Function(MirOp) encode,
) {
  final defs = {
    for (final b in before.blocks)
      for (final (v, op) in b.definitions) v: op,
  };
  final blocks = before.blocks;
  final fill = blocks.singleWhere(
    (b) => b.definitions.lastOrNull?.$2 is FillBits,
  );
  final (mark, op) = fill.definitions.single;
  final row = op as FillBits;
  final list = row.list, hit = row.step;
  final init = blocks.singleWhere(
    (b) => b.definitions.any((d) => d.$1 == list),
  );
  final head = (init.end as Jump).edge.block;
  final cursor = switch (defs[hit]) {
    ScanBytes(:final start) => start,
    _ => hit,
  };
  final gate = blocks.singleWhere((b) => b.parameters.contains(row.start));
  final cond = (gate.end as Branch).condition;
  final source = blocks.singleWhere(
    (b) => b.end.edges.any((e) => e.block == gate.id),
  );
  final join = (fill.end as Jump).edge;
  final back = blocks.singleWhere(
    (b) => b != init && b.end.edges.any((e) => e.block == head),
  );
  final len = (defs[list] as NewByteList).length;
  final site =
      '⟨${list.index},${len.index},${row.last.index},${init.id.index},'
      '${head.index},${cursor.index},${hit.index},${source.id.index},'
      '${gate.id.index},${row.start.index},${cond.index},${fill.id.index},'
      '${mark.index},${join.block.index},${_values(join.arguments)},${back.id.index}⟩';
  verifyMir(target, .functionOptimization, const {});
  final extra = counted.blocks.map((b) => b.id.index).reduce(max) + 1;
  final exit =
      (counted.blocks.singleWhere((b) => b.id == gate.id).end as Branch).yes;
  final labels =
      '$extra ${counted.valueLimit} ${exit.block.index} ${_values(exit.arguments)}';
  final base = _leanBlocks(counted, encode);
  void check(MirFunction original, String actual, bool ok) {
    final input = _leanBlocks(original, encode);
    out.writeln(
      'example : multiples.check $site $input $base $actual $labels = $ok := by decide +kernel',
    );
  }

  final actual = _leanBlocks(target, encode);
  check(before, actual, true);
  for (final fault in [
    (MirOp op) => op is IntMultiply && op.left == hit && op.right == hit
        ? IntAdd(hit, hit)
        : op,
    (MirOp op) =>
        op is FillBits ? FillBits(op.list, op.start, op.last, hit, op.bit) : op,
    (MirOp op) =>
        op is IntLiteral && op.value == 0x7fffffff ? IntLiteral(1 << 40) : op,
  ]) {
    check(before, _leanBlocks(target, (op) => encode(fault(op))), false);
  }
  final skipped = _skipProductRow(before, back);
  check(skipped, actual, false);
  if (optimizeByteLoops(skipped).blocks.any(
    (b) => b.definitions.any(
      (d) => d.$2 is FillBits && (d.$2 as FillBits).step != hit,
    ),
  )) {
    throw StateError('A missing row cannot cover its products.');
  }
}

Future<void> _tableRows(StringBuffer out) async {
  final bodies = await _userMir('test/collection/table.dart');
  final f = bodies.values.singleWhere((b) => b.declaration.name == 'weighted');
  final encode = _byteEncoding(f);
  final [checked, filled, scanned, counted, result] = _byteGraphs(f);
  _checkFills(out, checked, filled, encode);
  _productRows(out, scanned, counted, result, encode);
}

MirFunction _skipProductRow(MirFunction before, BasicBlock<MirOp> back) =>
    before.withBlocks([
      for (final b in before.blocks)
        if (b == back)
          BasicBlock(b.id, b.parameters, [
            for (final (v, o) in b.definitions)
              (v, o is IntLiteral && o.value == 1 ? IntLiteral(2) : o),
          ], b.end)
        else
          b,
    ]);
