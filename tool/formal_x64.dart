part of 'formal.dart';

/// Check whole leaves, including the argument and result registers.
Future<void> _checkX64(String lean, String bin) async {
  final out = StringBuffer('import dartc.x86_64.selection\nopen amd64\n');
  final random = Random(273);
  const id = (library: 'formal', name: 'leaf');
  List<int> emit(WordBuilder builder) {
    final fn = builder.finish();
    verifyLir(fn, {id: fn.parameters.length});
    return compileFunction(fn, id.name, (d) => d.name).code;
  }

  var selections = 0;
  for (var n = 0; n < 48; n++) {
    final i = n == 0 ? 0 : random.nextInt(6);
    final j = n == 0 ? 1 : random.nextInt(6);
    final k = n == 0 ? 1 : random.nextInt(6);
    final negative = n.isEven, reverse = n % 4 >= 2;
    final builder = WordBuilder(id), block = builder.block(n == 0 ? 2 : 6);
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
    final code = emit(builder);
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
  var divisions = 0;
  for (var k = 0; k < 63; k++) {
    final builder = WordBuilder(id), block = builder.block(1);
    final c = 1 << k;
    block.end = Return(
      block.add(UnsignedDivideI64(block.parameters.single, block.number(c))),
    );
    final code = emit(builder);
    out.writeln('example : divides $code $c = true := by decide +kernel');
    if (k == 1) {
      final broken = [...code]..[6] = 2;
      out.writeln('example : divides $broken $c = false := by decide +kernel');
    }
    divisions++;
  }
  _rewrote(selections, 'x64 word selection');
  _rewrote(divisions, 'x64 power-of-two division');
  final file = File('$lean/.lake/Selection.lean')..writeAsStringSync('$out');
  await _run(['$bin/lake', 'env', '$bin/lean', file.path], lean);
  stdout.writeln(
    'Lean accepts $selections x64 selections and $divisions divisions.',
  );
}
