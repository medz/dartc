part of 'formal.dart';

// Number operands by ABI argument position, independent of allocation.
// Use all pairs, including shared inputs and both extension bits on x64.
int _byteInstructions(StringBuffer out, Random random) {
  const id = (library: 'formal', name: 'indexed');
  var count = 0;
  for (var i = 0; i < 6; i++) {
    for (var j = 0; j < 6; j++) {
      final lit = 1 + random.nextInt(255);
      for (final op in ['read', 'write', 'literal $lit']) {
        final f = WordBuilder(id), b = f.block(6), p = b.parameters;
        final value = op == 'read'
            ? null
            : op == 'write'
            ? p[2]
            : b.number(lit);
        final address = b.add(AddI64(p[i], p[j]));
        if (value == null) {
          b.end = Return(b.add(LoadWord(address, .byte)));
        } else {
          b.add(StoreWord(address, value, .byte));
          b.end = Return(p[0]);
        }
        final body = f.finish();
        verifyLir(body, {id: 6});
        final arch = Uint32List.sublistView(
          arm.compileFunction(body, id.name, (d) => d.name).code,
        );
        final amd = compileFunction(body, id.name, (d) => d.name).code;
        void check(List<int> a, List<int> x, bool ok) => out.writeln(
          'example : indexed.check $a $x ⟨$i,$j,.$op⟩ = $ok := by decide +kernel',
        );
        check(arch, amd, true);
        if (i == 5 && j == 4) {
          for (final bit in [0, 5, 16, 22, 30]) {
            check([...arch]..[arch.length - 2] ^= 1 << bit, amd, false);
          }
          for (final k in [
            if (value == null) 0 else 3,
            amd.length - 2,
            amd.length - 3,
          ]) {
            check(arch, [...amd]..[k] ^= 1, false);
          }
        }
        count++;
      }
    }
  }
  _byteCandidates();
  return count + _byteConstants(out);
}

int _byteConstants(StringBuffer out) {
  const id = (library: 'formal', name: 'constant');
  var count = 0;
  for (final bits in [
    0,
    1,
    255,
    65535,
    0x0101010101010101,
    0x8080808080808080,
    0x5555555555555555,
    0xaaaaaaaaaaaaaaaa,
    0xff00ff00ff00ff00,
    0x0000ffff0000ffff,
  ]) {
    final checked = bits.bitLength <= 16 ? 'small' : 'constant';
    void check(List<int> a, bool ok) => out.writeln(
      'example : indexed.$checked $a (${BigInt.from(bits).toUnsigned(64)}) = $ok := by decide +kernel',
    );
    Uint32List emit(bool copy) {
      final f = WordBuilder(id), b = f.block();
      final n = b.number(bits);
      b.end = Return(copy ? b.add(CopyI64(n)) : n);
      final body = f.finish();
      verifyLir(body, {id: 0});
      return Uint32List.sublistView(
        arm.compileFunction(body, id.name, (d) => d.name).code,
      );
    }

    check(emit(false), true);
    final code = emit(true);
    check(code, true);
    for (final bit in [0, 5, 10]) {
      check([...code]..[0] ^= 1 << bit, false);
    }
    count++;
  }
  return count;
}

// The fused address must not consume a later use or a scratch register.
void _byteCandidates() {
  const id = (library: 'formal', name: 'pressure');
  var spills = 0;
  for (final reuse in [false, true]) {
    final f = WordBuilder(id), b = f.block(2);
    final base = b.parameters.first;
    final args = [
      for (var i = 0; i < 36; i++) b.add(LoadWord(base, .word, 8 * i)),
    ];
    final results = <ValueId>[];
    for (final arg in args) {
      final address = b.add(AddI64(base, arg));
      results.add(b.add(LoadWord(address, .byte)));
      if (reuse) results.add(address);
    }
    b.end = Return(results.reduce((a, v) => b.add(AddI64(a, v))));
    final body = f.finish();
    verifyLir(body, {id: 2});
    final alloc = Allocation(body), defs = body.blocks.single.definitions;
    for (var i = 1; i < defs.length; i++) {
      if (defs[i].$2 is! LoadWord ||
          (defs[i].$2 as LoadWord).width != AccessWidth.byte) {
        continue;
      }
      final op = defs[i - 1].$2 as AddI64;
      final a = alloc.locations[op.left]!, b = alloc.locations[op.right]!;
      final spill = !a.isRegister || !b.isRegister;
      if (spill) spills++;
      final use = alloc.byteAddress(defs[i - 1], defs[i]);
      if (use != (reuse || spill ? null : (a.register, b.register))) {
        throw StateError('Byte address consumed a live or spilled value.');
      }
    }
  }
  _rewrote(spills, 'spilled byte address operands');
}

Future<int> _orderedBlocks(StringBuffer out) async {
  bool moved(LirFunction body, {bool backEdge = false}) {
    final layout = Allocation(body).layout();
    final src = body.blocks.map((b) => b.id.index).toList();
    final dst = layout.map((b) => b.id.index).toList();
    if (!body.blocks.toSet().containsAll(layout)) {
      throw StateError('Layout rewrote block contents.');
    }
    void check(List<int> actual, bool ok) => out.writeln(
      'example : indexed.ordered $src $actual = $ok := by decide +kernel',
    );
    check(dst, true);
    check([...dst]..removeLast(), false);
    check([dst[1], dst.first, ...dst.skip(2)], false);
    if (backEdge) {
      return body.blocks.indexed.any((pair) {
        final (i, b) = pair;
        if (b.end case Branch(:final yes)
            when src.indexOf(yes.block.index) < i) {
          return dst.indexOf(b.id.index) + 1 == dst.indexOf(yes.block.index);
        }
        return false;
      });
    }
    return dst.indexed.any((p) => src[p.$1] != p.$2);
  }

  final parser = parseCommandInteger();
  if (!moved(parser, backEdge: true)) {
    throw StateError('No conditional loop rotation');
  }
  final users = await _userMir('bench/programs/sieve.dart');
  var count = 0;
  for (final f in users.values) {
    if (f.declaration.name == 'main') continue;
    for (final mir in [f, f.optimize()]) {
      if (moved(mir.lower(literal: (text) => text))) count++;
    }
  }
  return count;
}
