part of 'formal.dart';

/// Check whole leaves, including the argument and result registers.
Future<void> _checkX64(String lean, String bin) async {
  final out = StringBuffer('import dartc.x86_64.selection\nopen amd64\n');
  final selections = _testSelections(out);
  _checkZeroTransfers(out);
  var divisions = 0;
  for (var k = 0; k < 63; k++) {
    final builder = WordBuilder(_x64Leaf), block = builder.block(1);
    final c = 1 << k;
    block.end = Return(
      block.add(UnsignedDivideI64(block.parameters.single, block.number(c))),
    );
    final code = _emitLeaf(builder);
    out.writeln('example : divides $code $c = true := by decide +kernel');
    if (k == 1) {
      final broken = [...code]..[6] = 2;
      out.writeln('example : divides $broken $c = false := by decide +kernel');
    }
    divisions++;
  }
  final offsets = [-129, -128, 0, 4, 127, 128];
  for (final offset in offsets) {
    final f = WordBuilder(_x64Leaf);
    final b = f.block(1), yes = f.block(), no = f.block();
    final bit = b.add(LoadWord(b.parameters.single, .byte, offset));
    b.end = Branch(bit, yes.edge(), no.edge());
    yes.end = Return(yes.number(1));
    no.end = Return(no.number(0));
    final code = _emitLeaf(f);
    out.writeln(
      'example : readFlag $code = some ($offset) := by decide +kernel',
    );
    if (offset == 4) {
      for (final index in [0, 1, 3, 4, 5]) {
        final broken = [...code]..[index] ^= 1;
        out.writeln('example : readFlag $broken = none := by decide +kernel');
      }
    }
  }
  _rewrote(selections, 'x64 word selection');
  _rewrote(divisions, 'x64 power-of-two division');
  final file = File('$lean/.lake/Selection.lean')..writeAsStringSync('$out');
  await _run(['$bin/lake', 'env', '$bin/lean', file.path], lean);
  stdout.writeln(
    'Lean accepts $selections x64 selections, $divisions divisions and '
    '${offsets.length} byte tests.',
  );
}

const _x64Leaf = (library: 'formal', name: 'leaf');
List<int> _emitLeaf(WordBuilder builder) {
  final fn = builder.finish();
  verifyLir(fn, {_x64Leaf: fn.parameters.length});
  return compileFunction(fn, _x64Leaf.name, (d) => d.name).code;
}

/// Check both register banks, the return register and live condition flags.
void _checkZeroTransfers(StringBuffer out) {
  for (final jump in [false, true]) {
    final f = WordBuilder(_x64Leaf), b = f.block(jump ? 6 : 0);
    final zero = b.number(0);
    b.end = Return(
      jump ? b.add(CallDirect(_x64Leaf, List.filled(6, zero))) : zero,
    );
    final code = _emitLeaf(f);
    void check(List<int> bytes, bool ok) => out.writeln(
      'example : exitsWithZeros $bytes $jump = $ok := by decide +kernel',
    );
    check(code, true);
    // Change both ModR/M operands together to clear a different register.
    check([...code]..[1] ^= 9, false);
    if (jump) check([...code]..[8] ^= 4, false);
  }
  for (final keep in [false, true]) {
    final f = WordBuilder(_x64Leaf), b = f.block(2);
    final [c, v] = b.parameters;
    final zero = b.number(0);
    b.end = Return(b.add(SelectI64(c, keep ? v : zero, keep ? zero : v)));
    final code = _emitLeaf(f);
    out.writeln('example : selectZero $code = some $keep := by decide +kernel');
    if (keep) {
      final broken = [...code]..replaceRange(3, 8, [0x31, 0xc0]);
      out.writeln('example : selectZero $broken = none := by decide +kernel');
    }
  }
}

int _testSelections(StringBuffer out) {
  final random = Random(273);

  var selections = 0;
  for (var n = 0; n < 48; n++) {
    final i = n == 0 ? 0 : random.nextInt(6);
    final j = n == 0 ? 1 : random.nextInt(6);
    final k = n == 0 ? 1 : random.nextInt(6);
    final negative = n.isEven, reverse = n % 4 >= 2;
    final builder = WordBuilder(_x64Leaf),
        block = builder.block(n == 0 ? 2 : 6);
    final args = block.parameters;
    final x = block.add(AddI64(args[i], args[j])), zero = block.number(0);
    final condition = block.add(
      negative ? SignedLessI64(x, zero) : EqualI64(x, zero),
    );
    block.end = Return(
      block.add(
        SelectI64(condition, reverse ? x : args[k], reverse ? args[k] : x),
      ),
    );
    final code = _emitLeaf(builder);
    final inputs = '$i $j $k $negative $reverse';
    out.writeln('example : selects $code $inputs = true := by decide +kernel');
    if (n == 0) {
      for (final index in [0, 2, 3, 5, 7, 9, 10, 11]) {
        final broken = [...code];
        broken[index] ^= 1;
        out.writeln(
          'example : selects $broken $inputs = false := by decide +kernel',
        );
      }
    }
    selections++;
  }
  return selections;
}
