part of 'formal.dart';

// The source operands are ABI argument numbers. No register allocation
// result is used to construct the expected comparison.
int _unsignedComparisons(StringBuffer out) {
  const id = (library: 'formal', name: 'unsigned');
  var count = 0;
  void witness(int i, int? j, int? literal, bool swap, String use) {
    final f = WordBuilder(id);
    final b = f.block(6);
    final a = b.parameters[i];
    final k = j == null ? b.number(literal!) : b.parameters[j];
    final (l, r) = swap ? (k, a) : (a, k);
    final cmp = b.add(UnsignedLessI64(l, r));
    switch (use) {
      case 'bit':
        b.end = Return(cmp);
      case 'branch':
        final yes = f.block(), no = f.block();
        b.end = Branch(cmp, yes.edge(), no.edge());
        yes.end = Return(yes.number(7));
        no.end = Return(no.number(11));
      case 'select':
        b.end = Return(b.add(SelectI64(cmp, b.parameters[2], b.parameters[3])));
    }
    final body = f.finish();
    verifyLir(body, {id: 6});
    final armCode = Uint32List.sublistView(
      arm.compileFunction(body, id.name, (d) => d.name).code,
    );
    final x64Code = compileFunction(body, id.name, (d) => d.name).code;
    final p = '(.arg $i)';
    final q = j == null ? '(.literal ($literal))' : '(.arg $j)';
    final source = swap ? '⟨$q,$p,.$use⟩' : '⟨$p,$q,.$use⟩';
    void check(List<int> words, List<int> bytes, bool ok) => out.writeln(
      'example : unsignedCmp.check $words $bytes $source = $ok := by decide +kernel',
    );
    check(armCode, x64Code, true);
    count++;
    if (i == 4 && (j == 5 || literal == 10)) {
      final condition = use == 'branch' ? 1 : armCode.length - 2;
      for (final (index, bit) in [
        (0, 5),
        (condition, use == 'branch' ? 0 : 12),
        if (use == 'branch') (1, 5),
        (armCode.length - 1, 5),
      ]) {
        check([...armCode]..[index] ^= 1 << bit, x64Code, false);
      }
      final opcode =
          x64Code.length -
          switch (use) {
            'branch' => 14,
            'select' => 4,
            _ => 6,
          };
      for (final index in [0, opcode, if (use == 'branch') opcode + 1]) {
        check(armCode, [...x64Code]..[index] ^= 1, false);
      }
    }
  }

  for (final use in ['bit', 'select', 'branch']) {
    for (var i = 0; i < 6; i++) {
      for (var j = 0; j < 6; j++) {
        witness(i, j, null, false, use);
      }
      for (final n in [0, 10, 127, -1]) {
        witness(i, null, n, false, use);
      }
      witness(i, null, 10, true, use);
    }
  }
  return count;
}

int _logicalOperands(StringBuffer out) {
  const id = (library: 'formal', name: 'logical');
  var count = 0;
  for (final mask in [1, 32, -16, 0xffff, 0x5555555555555555, 1 << 63]) {
    for (final swap in [false, true]) {
      for (final op in ['band', 'bor', 'xor']) {
        final f = WordBuilder(id), b = f.block(6);
        final i = count % 6;
        final n = b.parameters[i], literal = b.number(mask);
        final (x, y) = swap ? (literal, n) : (n, literal);
        final result = b.add(switch (op) {
          'bor' => OrI64(x, y),
          'xor' => XorI64(x, y),
          _ => AndI64(x, y),
        });
        b.end = Return(result);
        final body = f.finish();
        verifyLir(body, {id: 6});
        final [word, ret] = Uint32List.sublistView(
          arm.compileFunction(body, id.name, (d) => d.name).code,
        );
        if (ret != 0xd65f03c0) throw StateError('Missing return');
        void test(int w, bool ok) => out.writeln(
          'example : logical $w 0 $i .$op (BitVec.ofInt 64 ($mask)) = $ok := by decide +kernel',
        );
        test(word, true);
        if (mask == 32 && swap) {
          for (final bit in [0, 5, 10, 29]) {
            test(word ^ (1 << bit), false);
          }
        }
        count++;
      }
    }
  }
  return count;
}
