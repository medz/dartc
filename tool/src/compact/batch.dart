import 'package:dartc_compiler/lir.dart';

/// Emits the leaf which executes canonical compact instructions until the next
/// call, allocation, exception, backward edge or externally resolved binding.
///
/// The four input words are the bytecode address, the next SSA slot, the
/// register-bank address and the transfer-state address. On return, the first
/// unconsumed opcode is at the returned address. The state holds the updated
/// SSA cursor and block number, then the body, code, edge scratch and symbol
/// bindings addresses supplied by the frame. The leaf has no safepoints.
LirFunction emitCompactBatch(
  LirFunction placeholder, {
  required bool hasBindings,
}) => _Batch(placeholder, hasBindings).build();

final class _Batch(final LirFunction placeholder, final bool hasBindings) {
  final blocks = <LirBlock>[];
  late final LirBlock entry, loop, stop, write;
  late final LirValue instruction, cursor, registers, state, opcode, payload;
  LirBlock block([List<LirType> parameters = const []]) {
    final b = LirBlock(parameters);
    blocks.add(b);
    return b;
  }

  LirValue constant(LirBlock b, int v) => b.add(ConstInt(v));
  LirValue binary(LirBlock b, IntOp o, LirValue a, LirValue z) =>
      b.add(IntBinary(o, a, z));
  LirValue immediate(LirBlock b, IntOp o, LirValue a, int n) =>
      binary(b, o, a, constant(b, n));
  LirValue advance(LirBlock b, LirValue payload, int n) =>
      b.add(PtrAdd(payload, constant(b, n)));
  void jumpTo(LirBlock b, LirBlock d, [List<LirValue> args = const []]) =>
      b.end(Jump(LirEdge(d, args)));
  void branch(LirBlock b, LirValue t, LirBlock y, LirBlock n) =>
      b.end(Branch(t, LirEdge(y), LirEdge(n)));
  LirValue compare(LirBlock b, Relation r, LirValue a, int n) =>
      b.add(Compare(r, a, constant(b, n)));
  LirFunction build() {
    entry = block(placeholder.signature.parameters);
    loop = block([.ptr, .i64]);
    instruction = loop.parameters[0];
    cursor = loop.parameters[1];
    registers = entry.add(Convert(.intToPtr, entry.parameters[2]));
    state = entry.add(Convert(.intToPtr, entry.parameters[3]));
    jumpTo(entry, loop, [
      entry.add(Convert(.intToPtr, entry.parameters[0])),
      entry.parameters[1],
    ]);
    opcode = loop.add(Load(.u8, instruction));
    payload = advance(loop, instruction, 1);
    stop = block();
    write = block([.ptr, .i64]);
    stop.add(Store(.i64, state, cursor));
    stop.end(Return(stop.add(Convert(.ptrToInt, instruction))));
    write.add(
      Store(
        .i64,
        registers,
        write.parameters[1],
        index: immediate(write, .shl, cursor, 3),
      ),
    );
    jumpTo(write, loop, [
      write.parameters[0],
      immediate(write, .add, cursor, 1),
    ]);

    final integer = block(),
        literal = block(),
        nil = block(),
        arithmetic = block(),
        conv = block(),
        memory = block(),
        floatCmp = block();
    final lowOrMath = block(), low = block(), math = block(), high = block();
    branch(loop, compare(loop, .ult, opcode, 52), lowOrMath, high);
    final terminal = block();
    branch(high, compare(high, .ult, opcode, 96), memory, terminal);
    forward(terminal);
    branch(lowOrMath, compare(lowOrMath, .ult, opcode, 16), low, math);
    final binding = hasBindings ? block() : stop;
    dispatch(low, opcode, {
      0: integer,
      1: literal,
      2: nil,
      if (hasBindings) 3: binding,
      if (hasBindings) 4: binding,
      8: arithmetic,
      12: floatCmp,
    });
    if (hasBindings) symbol(binding);
    branch(math, compare(math, .ult, opcode, 44), arithmetic, conv);
    final (k, kn, cv) = readInteger(integer, payload);
    jumpTo(k, write, [kn, cv]);
    jumpTo(literal, write, [
      advance(literal, payload, 8),
      literal.add(Load(.i64, payload)),
    ]);
    jumpTo(nil, write, [payload, constant(nil, 0)]);

    numbers(arithmetic);
    floats(floatCmp);
    convert(conv);
    access(memory);
    return LirFunction(placeholder.name, placeholder.signature, blocks);
  }

  // One-byte arguments dominate. Their fall-through does no continuation work.
  (LirBlock, LirValue, LirValue) readInteger(
    LirBlock b,
    LirValue at, {
    bool zigzag = true,
  }) {
    final y = b.add(Load(.u8, at)), nx = advance(b, at, 1);
    final slow = block([.ptr, .i64, .i64]), done = block([.ptr, .i64]);
    b.end(
      Branch(
        compare(b, .ult, y, 128),
        LirEdge(done, [nx, y]),
        LirEdge(slow, [nx, immediate(b, .and, y, 127), constant(b, 7)]),
      ),
    );
    final [si, acc, shift] = slow.parameters;
    final v = slow.add(Load(.u8, si)), sn = advance(slow, si, 1);
    final z = binary(
      slow,
      .or,
      acc,
      binary(slow, .shl, immediate(slow, .and, v, 127), shift),
    );
    slow.end(
      Branch(
        compare(slow, .ult, v, 128),
        LirEdge(done, [sn, z]),
        LirEdge(slow, [sn, z, immediate(slow, .add, shift, 7)]),
      ),
    );
    final [end, n] = done.parameters;
    if (!zigzag) return (done, end, n);
    final val = binary(
      done,
      .xor,
      immediate(done, .shr, n, 1),
      binary(done, .sub, constant(done, 0), immediate(done, .and, n, 1)),
    );
    return (done, end, val);
  }

  (LirBlock, LirValue, LirValue) operand(LirBlock b, LirValue at) {
    final (d, n, delta) = readInteger(b, at);
    final ix = binary(d, .sub, cursor, delta);
    return (
      d,
      n,
      d.add(Load(.i64, registers, index: immediate(d, .shl, ix, 3))),
    );
  }

  void dispatch(LirBlock b, LirValue key, Map<int, LirBlock> cases) {
    final sorted = cases.keys.toList()..sort();
    void walk(LirBlock here, List<int> ks) {
      if (ks.length == 1) {
        branch(here, compare(here, .eq, key, ks[0]), cases[ks[0]]!, stop);
        return;
      }
      final half = ks.length ~/ 2;
      final l = block(), r = block();
      branch(here, compare(here, .ult, key, ks[half]), l, r);
      walk(l, ks.sublist(0, half));
      walk(r, ks.sublist(half));
    }

    walk(b, sorted);
  }

  void forward(LirBlock terminal) {
    final jump = block(), conditional = block(), other = block();
    branch(terminal, compare(terminal, .eq, opcode, 96), jump, other);
    branch(other, compare(other, .eq, opcode, 97), conditional, stop);
    final stream = block([.ptr, .i64]);
    jumpTo(jump, stream, [payload, constant(jump, 1)]);
    final (t, after, nonzero) = operand(conditional, payload);
    jumpTo(t, stream, [after, compare(t, .ne, nonzero, 0)]);
    final [edgep, taken] = stream.parameters;
    final (a, ap, relative) = readInteger(stream, edgep);
    final (b, bp, count) = readInteger(a, ap, zigzag: false);
    final id = b.add(Load(.i64, state, offset: 8)),
        target = binary(b, .add, id, relative);
    final begin = block(),
        copy = block([.ptr, .i64]),
        read = block(),
        save = block(),
        next = block([.ptr, .i64]);
    final backwards = binary(b, .and, taken, b.add(Compare(.le, target, id)));
    branch(b, backwards, stop, begin);
    final scratch = begin.add(Load(.ptr, state, offset: 32));
    jumpTo(begin, copy, [bp, constant(begin, 0)]);
    final [cp, idx] = copy.parameters;
    final ended = block();
    branch(copy, copy.add(Compare(.ult, idx, count)), read, ended);
    // Only the taken edge copies registers into parallel-move scratch.
    final (rb, rp, delta) = readInteger(read, cp);
    rb.end(Branch(taken, LirEdge(save), LirEdge(next, [rp, idx])));
    final from = binary(save, .sub, cursor, delta);
    final value = save.add(
      Load(.i64, registers, index: immediate(save, .shl, from, 3)),
    );
    save.add(Store(.i64, scratch, value, index: immediate(save, .shl, idx, 3)));
    jumpTo(save, next, [rp, idx]);
    jumpTo(next, copy, [
      next.parameters[0],
      immediate(next, .add, next.parameters[1], 1),
    ]);
    final enter = block();
    ended.end(
      Branch(taken, LirEdge(enter), LirEdge(stream, [cp, constant(ended, 1)])),
    );
    enterEdge(enter, target, count, scratch);
  }

  void enterEdge(
    LirBlock enter,
    LirValue target,
    LirValue count,
    LirValue scratch,
  ) {
    final body = enter.add(Load(.ptr, state, offset: 16)),
        code = enter.add(Load(.ptr, state, offset: 24));
    final q = enter.add(PtrAdd(body, immediate(enter, .shl, target, 3)));
    final nptr = enter.add(PtrAdd(code, enter.add(Load(.u32, q, offset: 28))));
    final base = enter.add(Load(.u32, q, offset: 32));
    final (d, end, nparams) = readInteger(enter, nptr, zigzag: false);
    final payload = d.add(
      PtrAdd(end, immediate(d, .shr, immediate(d, .add, nparams, 3), 2)),
    );
    final valid = block([.i64]), load = block(), done = block();
    d.end(
      Branch(
        d.add(Compare(.eq, count, nparams)),
        LirEdge(valid, [constant(d, 0)]),
        LirEdge(stop),
      ),
    );
    final k = valid.parameters[0];
    branch(valid, valid.add(Compare(.ult, k, count)), load, done);
    final argValue = load.add(
      Load(.i64, scratch, index: immediate(load, .shl, k, 3)),
    );
    final slot = binary(load, .add, base, k);
    load.add(
      Store(.i64, registers, argValue, index: immediate(load, .shl, slot, 3)),
    );
    jumpTo(load, valid, [immediate(load, .add, k, 1)]);
    done.add(Store(.i64, state, target, offset: 8));
    jumpTo(done, loop, [payload, binary(done, .add, base, count)]);
  }

  void symbol(LirBlock binding) {
    final (b, end, id) = readInteger(binding, payload, zigzag: false);
    final bindings = b.add(Load(.ptr, state, offset: 40));
    final global = b.add(
      Load(.u32, bindings, index: immediate(b, .shl, id, 2)),
    );
    final offset = immediate(b, .shl, global, 2);
    final k = b.add(
      Load(.i32, b.add(SymbolAddress('.coldKinds')), index: offset),
    );
    final normal = block(), check = block(), iso = block();
    branch(b, compare(b, .eq, k, 0), normal, check);
    final table = normal.add(SymbolAddress('.coldSymbols'));
    final delta = normal.add(Load(.i32, table, index: offset));
    final localAddress = normal.add(PtrAdd(table, delta));
    jumpTo(normal, write, [end, normal.add(Convert(.ptrToInt, localAddress))]);
    // External bindings remain at the managed resolver. Isolate addresses
    // must be computed against the current isolate for every invocation.
    branch(check, compare(check, .gt, k, 0), iso, stop);
    final displacement = immediate(iso, .sub, k, 0x40000000);
    final anchor = iso.add(SymbolAddress('.coldIsolateAnchor'));
    final address = iso.add(PtrAdd(anchor, displacement));
    jumpTo(iso, write, [end, iso.add(Convert(.ptrToInt, address))]);
  }

  void numbers(LirBlock arithmetic) {
    final (a, an, ad) = readInteger(arithmetic, payload);
    final cell = binary(a, .sub, cursor, ad),
        x = a.add(Load(.i64, registers, index: immediate(a, .shl, cell, 3)));
    final unary = block(), twoArguments = block();
    final isUnary = binary(
      a,
      .or,
      compare(a, .eq, opcode, 32),
      compare(a, .eq, opcode, 33),
    );
    branch(a, isUnary, unary, twoArguments);
    final uops = <int, LirBlock>{};
    for (final (i, kind) in FloatUnaryOp.values.indexed) {
      final o = block();
      uops[32 + i] = o;
      jumpTo(o, write, [an, asBits(o, o.add(FloatUnary(kind, asFloat(o, x))))]);
    }
    dispatch(unary, opcode, uops);
    final (b, bn, y) = operand(twoArguments, an);
    binaryOps(b, bn, x, y);
  }

  void binaryOps(LirBlock b, LirValue bn, LirValue x, LirValue y) {
    final intAndFp = <int, LirBlock>{};
    for (final (i, kind) in IntOp.values.indexed) {
      final o = block();
      intAndFp[16 + i] = o;
      // LIR permits only nonzero divisors and shifts of 0..63. Let the managed
      // operation decide language behavior outside that range.
      var calc = o;
      if (kind == IntOp.div || kind == IntOp.rem) {
        calc = block();
        branch(o, compare(o, .ne, y, 0), calc, stop);
      }
      if (kind == IntOp.shl || kind == IntOp.shr || kind == IntOp.sar) {
        calc = block();
        branch(o, compare(o, .ult, y, 64), calc, stop);
      }
      jumpTo(calc, write, [bn, binary(calc, kind, x, y)]);
    }
    intAndFp[8] = intAndFp[16]!;
    for (final (i, kind) in FloatOp.values.indexed) {
      final o = block();
      intAndFp[28 + i] = o;
      jumpTo(o, write, [
        bn,
        asBits(o, o.add(FloatBinary(kind, asFloat(o, x), asFloat(o, y)))),
      ]);
    }
    for (final (i, rel) in Relation.values.indexed) {
      final o = block();
      intAndFp[34 + i] = o;
      jumpTo(o, write, [bn, o.add(Compare(rel, x, y))]);
    }
    dispatch(b, opcode, intAndFp);
  }

  LirValue asFloat(LirBlock b, LirValue x) =>
      b.add(Convert(.intBitsToFloat, x));
  LirValue asBits(LirBlock b, LirValue x) => b.add(Convert(.floatBitsToInt, x));
  void floats(LirBlock floatCmp) {
    final rel = floatCmp.add(Load(.u8, payload));
    final (fa, fn, fx) = operand(floatCmp, advance(floatCmp, payload, 1));
    final (fb, fe, fy) = operand(fa, fn);
    final fcodes = <int, LirBlock>{};
    for (final (i, kind) in Relation.values.take(6).indexed) {
      final o = block();
      fcodes[i] = o;
      jumpTo(o, write, [
        fe,
        o.add(Compare(kind, asFloat(o, fx), asFloat(o, fy))),
      ]);
    }
    dispatch(fb, rel, fcodes);
  }

  void convert(LirBlock conv) {
    final (v, vn, w) = operand(conv, payload);
    final ci = block(), cf = block(), pass = block(), cother = block();
    branch(v, compare(v, .eq, opcode, 44), ci, cother);
    branch(cother, compare(cother, .eq, opcode, 45), cf, pass);
    jumpTo(ci, write, [vn, asBits(ci, ci.add(Convert(.intToFloat, w)))]);
    jumpTo(cf, write, [vn, cf.add(Convert(.floatToInt, asFloat(cf, w)))]);
    jumpTo(pass, write, [vn, w]);
  }

  void access(LirBlock memory) {
    final (offb, offend, offset) = readInteger(memory, payload);
    final (mb, mn, base) = operand(offb, offend);
    final ea = binary(mb, .add, base, offset),
        store = compare(mb, .uge, opcode, 74);
    // Load and store use the same 11 widths, with or without an index.
    final kind = binary(
      mb,
      .sub,
      immediate(mb, .sub, opcode, 52),
      binary(mb, .mul, store, constant(mb, 22)),
    );
    final ix = block(), at = block([.ptr, .i64, .i64]);
    mb.end(
      Branch(
        compare(mb, .uge, kind, 11),
        LirEdge(ix),
        LirEdge(at, [mn, ea, kind]),
      ),
    );
    final (ib, ip2, idx) = operand(ix, mn);
    jumpTo(ib, at, [
      ip2,
      binary(ib, .add, ea, idx),
      immediate(ib, .sub, kind, 11),
    ]);
    final [me, address, width] = at.parameters;
    final memptr = at.add(Convert(.intToPtr, address));
    final wr = block(), rd = block();
    branch(at, store, wr, rd);
    final (wb, we, word) = operand(wr, me);
    final reads = <int, LirBlock>{}, writes = <int, LirBlock>{};
    for (final (i, t) in Width.values.indexed) {
      // Reference/pointer slots contain one raw word. Register roots are copied
      // only at actual safepoints, just as with the managed interpreter.
      final rawWidth = t == Width.ref || t == Width.ptr ? Width.i64 : t;
      final r = block(), z = block();
      reads[i] = r;
      writes[i] = z;
      final loaded = r.add(Load(rawWidth, memptr));
      jumpTo(r, write, [
        me,
        rawWidth.type == LirType.f64 ? asBits(r, loaded) : loaded,
      ]);
      z.add(
        Store(
          rawWidth,
          memptr,
          rawWidth.type == LirType.f64 ? asFloat(z, word) : word,
        ),
      );
      jumpTo(z, loop, [we, cursor]);
    }
    dispatch(rd, width, reads);
    dispatch(wb, width, writes);
  }
}
