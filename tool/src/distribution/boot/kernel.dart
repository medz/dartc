import 'package:dartc_compiler/lir.dart';

// Native C ABI, integer/pointer values only. The caller owns the six buffers.
// scratch[0] is the cursor; the remaining pairs index each shared byte record.
final ptr = LirType.ptr, word = LirType.i64;
final readSignature = LirSignature([ptr], word);
final hydrateSignature = LirSignature([ptr, ptr, ptr, ptr, ptr, ptr]);
final copySignature = LirSignature([ptr, ptr, word], ptr);
const reader = '.hydrate.readU', hydrator = '.hydrate.data';
const addresses = '.hydrate.addresses',
    roStart = '.hydrate.roStart',
    roEnd = '.hydrate.roEnd';

extension Ops on LirBlock {
  LirValue c(int n) => add(ConstInt(n));
  LirValue op(IntOp o, LirValue x, LirValue y) => add(IntBinary(o, x, y));
  LirValue plus(LirValue p, LirValue n) => add(PtrAdd(p, n));
  LirValue num(LirValue p) => add(Convert(.ptrToInt, p));
  LirValue get(Width w, LirValue p, [int offset = 0]) =>
      add(Load(w, p, offset: offset));
  void put(Width w, LirValue p, LirValue v, [int offset = 0]) =>
      add(Store(w, p, v, offset: offset));
  LirValue read(LirValue cursor) => add(Call(reader, readSignature, [cursor]));
  LirValue address(LirValue base, LirValue id) {
    final delta = add(Load(.i32, base, index: op(.shl, id, c(2))));
    return plus(base, delta);
  }

  void go(LirBlock next, [List<LirValue> xs = const []]) =>
      end(Jump(LirEdge(next, xs)));
  void choose(LirValue cond, LirBlock yes, LirBlock no) =>
      end(Branch(cond, LirEdge(yes), LirEdge(no)));
}

LirFunction readUnsigned() {
  final first = LirBlock([ptr]), loop = LirBlock([ptr, word, word]);
  final next = LirBlock(), done = LirBlock();
  final cursor = first.parameters.single;
  first.go(loop, [first.get(.ptr, cursor), first.c(0), first.c(0)]);
  final [at, shift, bits] = loop.parameters;
  final octet = loop.get(.u8, at);
  final payload = loop.op(.and, octet, loop.c(127));
  final result = loop.op(.or, bits, loop.op(.shl, payload, shift));
  final after = loop.plus(at, loop.c(1));
  loop.choose(loop.add(Compare(.ult, octet, loop.c(128))), done, next);
  next.go(loop, [after, next.op(.add, shift, next.c(7)), result]);
  done.put(.ptr, cursor, after);
  done.end(Return(result));
  return LirFunction(reader, readSignature, [first, loop, next, done]);
}

// The bytecode directory and instruction stream are independently compressed.
// Recreate the constant's direct-access block indices without heap or pointers.
const bodyName = '.hydrate.coldBodies';
final bodySignature = LirSignature([ptr, ptr, ptr, ptr]);

LirFunction assembleBodies() {
  final first = LirBlock(bodySignature.parameters),
      head = LirBlock([word, ptr, ptr]);
  final one = LirBlock(), blocks = LirBlock([word, ptr, word, word]);
  final next = LirBlock(), copy = LirBlock(), done = LirBlock();
  final [out, layout, instructions, cursor] = first.parameters;
  first.put(.ptr, cursor, layout);
  first.go(head, [first.read(cursor), out, instructions]);
  final [remaining, dest, ops] = head.parameters;
  head.choose(remaining, one, done);
  final n = one.read(cursor), nb = one.read(cursor), cap = one.read(cursor);
  final roots = one.read(cursor),
      sig = one.read(cursor),
      bytes = one.read(cursor);
  final offset = one.op(.add, one.c(28), one.op(.shl, nb, one.c(3)));
  one.put(.i32, dest, n);
  one.put(.i32, dest, nb, 4);
  one.put(.i32, dest, cap, 8);
  one.put(.i32, dest, roots, 12);
  one.put(.i32, dest, one.c(0), 16);
  one.put(.i32, dest, offset, 20);
  one.put(.i32, dest, sig, 24);
  one.put(.i32, dest, one.c(0), 28);
  one.put(.i32, dest, one.c(0), 32);
  one.go(blocks, [
    one.op(.sub, nb, one.c(1)),
    one.plus(dest, one.c(36)),
    one.c(0),
    one.c(0),
  ]);
  final [left, at, pc, reg] = blocks.parameters;
  blocks.choose(left, next, copy);
  final newPc = next.op(.add, pc, next.read(cursor)),
      newReg = next.op(.add, reg, next.read(cursor));
  next.put(.i32, at, newPc);
  next.put(.i32, at, newReg, 4);
  next.go(blocks, [
    next.op(.sub, left, next.c(1)),
    next.plus(at, next.c(8)),
    newPc,
    newReg,
  ]);
  final write = copy.plus(dest, offset);
  copy.add(Call('memcpy', copySignature, [write, ops, bytes]));
  copy.go(head, [
    copy.op(.sub, remaining, copy.c(1)),
    copy.plus(write, bytes),
    copy.plus(ops, bytes),
  ]);
  done.end(Return());
  return LirFunction(bodyName, bodySignature, [
    first,
    head,
    one,
    blocks,
    next,
    copy,
    done,
  ]);
}

final class _Restorer() {
  final first = LirBlock(hydrateSignature.parameters);
  final poolHead = LirBlock([ptr]),
      poolRecord = LirBlock(),
      refsStart = LirBlock();
  final refHead = LirBlock(),
      row = LirBlock(),
      table = LirBlock(),
      object = LirBlock(),
      plain = LirBlock();
  final classify = LirBlock(),
      cold = LirBlock(),
      parts = LirBlock(),
      partHead = LirBlock([word, ptr]),
      piece = LirBlock();
  final tableHead = LirBlock([word, ptr]), tableRow = LirBlock();
  final patchHead = LirBlock([word, word]),
      patchRow = LirBlock(),
      done = LirBlock();

  late final poolBegin = first.parameters[0],
      poolEnd = first.parameters[1],
      refsBegin = first.parameters[2],
      refsEnd = first.parameters[3],
      offsets = first.parameters[4],
      cursor = first.parameters[5];
  late final index = first.plus(cursor, first.c(8));
  late final LirValue dest;

  LirFunction build() {
    indexPool();
    restoreBodies();
    restoreTable();
    restoreObject();
    done.end(Return());
    return LirFunction(hydrator, hydrateSignature, [
      first,
      poolHead,
      poolRecord,
      refsStart,
      refHead,
      row,
      classify,
      cold,
      plain,
      parts,
      partHead,
      piece,
      table,
      tableHead,
      tableRow,
      object,
      patchHead,
      patchRow,
      done,
    ]);
  }

  void indexPool() {
    first.put(.ptr, cursor, poolBegin);
    first.go(poolHead, [index]);
    final slot = poolHead.parameters.single;
    poolHead.choose(
      poolHead.add(Compare(.eq, poolHead.get(.ptr, cursor), poolEnd)),
      refsStart,
      poolRecord,
    );
    final length = poolRecord.read(cursor),
        bytes = poolRecord.get(.ptr, cursor);
    poolRecord.put(.ptr, slot, bytes);
    poolRecord.put(.i64, slot, length, 8);
    poolRecord.put(.ptr, cursor, poolRecord.plus(bytes, length));
    poolRecord.go(poolHead, [poolRecord.plus(slot, poolRecord.c(16))]);
    refsStart.put(.ptr, cursor, refsBegin);
    refsStart.go(refHead);
    refHead.choose(
      refHead.add(Compare(.eq, refHead.get(.ptr, cursor), refsEnd)),
      done,
      row,
    );
    final tag = row.read(cursor);
    dest = row.address(offsets, row.read(cursor));
    row.choose(row.add(Compare(.eq, tag, row.c(4))), cold, classify);
    classify.choose(
      classify.add(Compare(.eq, tag, classify.c(3))),
      parts,
      plain,
    );
    plain.choose(plain.add(Compare(.eq, tag, plain.c(2))), table, object);
  }

  void restoreBodies() {
    LirValue indexed(LirBlock b, LirValue id) =>
        b.plus(index, b.op(.shl, id, b.c(4)));
    final prefix = indexed(cold, cold.read(cursor));
    final layoutRecord = indexed(cold, cold.read(cursor)),
        operations = indexed(cold, cold.read(cursor));
    final bytesInHeader = cold.get(.i64, prefix, 8);
    cold.add(
      Call('memcpy', copySignature, [
        dest,
        cold.get(.ptr, prefix),
        bytesInHeader,
      ]),
    );
    // Save/restore the outer stream cursor in native SSA across the nested decoder.
    final nextRef = cold.get(.ptr, cursor);
    cold.add(
      Call(bodyName, bodySignature, [
        cold.plus(dest, bytesInHeader),
        cold.get(.ptr, layoutRecord),
        cold.get(.ptr, operations),
        cursor,
      ]),
    );
    cold.put(.ptr, cursor, nextRef);
    cold.go(refHead);
    parts.go(partHead, [parts.read(cursor), dest]);
    final [count, where] = partHead.parameters;
    partHead.choose(count, piece, refHead);
    final number = piece.read(cursor),
        slice = piece.plus(index, piece.op(.shl, number, piece.c(4)));
    final bytesInPiece = piece.get(.i64, slice, 8);
    piece.add(
      Call('memcpy', copySignature, [
        where,
        piece.get(.ptr, slice),
        bytesInPiece,
      ]),
    );
    piece.go(partHead, [
      piece.op(.sub, count, piece.c(1)),
      piece.plus(where, bytesInPiece),
    ]);
  }

  void restoreTable() {
    table.go(tableHead, [table.read(cursor), dest]);
    final [left, out] = tableHead.parameters;
    tableHead.choose(left, tableRow, refHead);
    final dst = tableRow.address(offsets, tableRow.read(cursor));
    final distance = tableRow.op(.sub, tableRow.num(dst), tableRow.num(dest));
    tableRow.put(.i32, out, distance);
    tableRow.go(tableHead, [
      tableRow.op(.sub, left, tableRow.c(1)),
      tableRow.plus(out, tableRow.c(4)),
    ]);
  }

  void restoreObject() {
    final id = object.read(cursor);
    object.read(
      cursor,
    ); // Each symbol's target region already fixes mutability.
    final refs = object.read(cursor);
    final record = object.plus(index, object.op(.shl, id, object.c(4)));
    object.add(
      Call('memcpy', copySignature, [
        dest,
        object.get(.ptr, record),
        object.get(.i64, record, 8),
      ]),
    );
    object.go(patchHead, [refs, object.c(0)]);
    final [remaining, previous] = patchHead.parameters;
    patchHead.choose(remaining, patchRow, refHead);
    final position = patchRow.op(.add, previous, patchRow.read(cursor));
    final target = patchRow.address(offsets, patchRow.read(cursor)),
        zig = patchRow.read(cursor);
    final sign = patchRow.op(
      .sub,
      patchRow.c(0),
      patchRow.op(.and, zig, patchRow.c(1)),
    );
    final addend = patchRow.op(
      .xor,
      patchRow.op(.shr, zig, patchRow.c(1)),
      sign,
    );
    patchRow.put(
      .ptr,
      patchRow.plus(dest, position),
      patchRow.plus(target, addend),
    );
    patchRow.go(patchHead, [
      patchRow.op(.sub, remaining, patchRow.c(1)),
      position,
    ]);
  }
}

LirModule loaderModule() => LirModule(
  data: [
    for (final s in [addresses, roStart, roEnd]) LirData(s, [0]),
  ],
  externals: [LirExternal('memcpy', copySignature)],
  functions: [readUnsigned(), assembleBodies(), _Restorer().build()],
);
