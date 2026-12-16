part of 'formal.dart';

/// Expand each initialized word from the LIR, independently of the
/// instruction selector's grouping and choice of displacement width.
int _clearedWords(StringBuffer out) {
  var total = 0;
  for (final (base, off, n) in [
    (0, 0, 2),
    (1, 8, 3),
    (2, -16, 2),
    (3, 120, 4),
    (4, 128, 7),
    (5, 4096, 8),
    (5, -1024, 3),
  ]) {
    const id = (library: 'formal', name: 'initial');
    final f = WordBuilder(id), b = f.block(6);
    final zero = b.number(0);
    for (var i = 0; i < n; i++) {
      b.add(InitializeWord(b.parameters[base], zero, off + 8 * i));
    }
    b.end = Return(b.parameters.first);
    final body = f.finish();
    verifyLir(body, {id: 6});
    final values = <ValueId, int>{};
    final writes = <(int, int, int)>[];
    for (final (v, op) in body.blocks.single.definitions) {
      switch (op) {
        case ConstI64(:final bits):
          values[v] = bits;
        case InitializeWord(:final address, :final value, :final offset):
          writes.add((
            body.parameters.indexOf(address),
            offset,
            values[value]!,
          ));
        default:
          throw StateError('Unexpected initialization $op');
      }
    }
    final code = compileFunction(body, id.name, (d) => d.name).code;
    void check(List<int> bytes, bool ok) => out.writeln(
      'example : series.clear.accepts $writes $bytes = $ok := by decide +kernel',
    );
    check(code, true);
    total++;
    if (base == 0) {
      // Return register, source lane, prefix, opcode, base and RET.
      for (final at in [2, 4, 7, 8, 10, 11, 12]) {
        check([...code]..[at] ^= 1, false);
      }
    } else {
      // An unchanged byte count must not hide the wrong last field.
      check([...code]..[code.length - 2] ^= 8, false);
      if (n.isOdd) check([...code]..removeAt(code.lastIndexOf(0xf2)), false);
    }
  }
  return total;
}
