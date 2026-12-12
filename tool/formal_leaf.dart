part of 'formal.dart';

/// A scalar method whose two field reads and product replace one ordinary
/// call. The caller still needs a word that was live across that call.
Future<void> _checkLeaves(String lean, String bin) async {
  final out = StringBuffer('import dartc.optimize.leaf\nopen leaf mir\n');
  final random = Random(273);
  var checked = 0;
  for (var i = 0; i < 24; i++) {
    final field = random.nextInt(8), other = i.isEven ? field : field + 1;
    final arg = random.nextInt(2);
    const p = ValueId(0), a = ValueId(1), b = ValueId(2), c = ValueId(3);
    const signature = CallSignature(references: {0});
    final callee = MirFunction(_outside, [
      BasicBlock(
        const BlockId(0),
        [p],
        [
          (a, ReadField(p, field)),
          (b, ReadField(p, other)),
          (c, IntMultiply(a, b)),
        ],
        Return(c),
      ),
    ], signature: signature);
    final caller = MirFunction(_self, [
      BasicBlock(
        const BlockId(0),
        [p, a],
        [
          (b, StaticCall(_outside, [ValueId(arg)], signature: signature)),
          (c, IntAdd(b, ValueId(1 - arg))),
        ],
        Return(c),
      ),
    ], signature: CallSignature(references: {arg}));
    final expanded = LeafInliner({_outside: callee})
        .inline(caller, maxValues: caller.valueLimit + callee.valueLimit);
    if (identical(caller, expanded)) {
      throw StateError('An ordinary field reader was left out.');
    }
    for (final f in [callee, caller, expanded]) {
      verifyMir(f, .libraryOptimization, {_outside: 1, _self: 2}, closed: true);
    }
    final input = '${_leafMir(callee)} ${_leafMir(caller)}';
    final result = _leafMir(expanded);
    out.writeln('example : accepts $input $result = true := by decide +kernel');
    if (i == 1) {
      for (final broken in [
        result.replaceFirst(' $field)', ' $other)'),
        result.replaceFirst('.other 0', '.other 1'),
        result.replaceFirst('(.ret 3)', '(.ret 0)'),
        result.replaceFirst('[0, 1]', '[1, 0]'),
      ]) {
        out.writeln(
          'example : accepts $input $broken = false := by decide +kernel',
        );
      }
    }
    checked++;
  }
  _rewrote(checked, 'LeafInliner');
  final file = File('$lean/.lake/Leaves.lean')..writeAsStringSync('$out');
  await _run(['$bin/lake', 'env', '$bin/lean', file.path], lean);
  stdout.writeln('Lean accepts $checked inlined field readers.');
}

String _leafMir(MirFunction f) => _leanBlocks(
  f,
  (op) => switch (op) {
    ReadField(:final receiver, :final field, reference: false) =>
      '(.read ${receiver.index} $field)',
    IntAdd(:final left, :final right) => '(.add ${left.index} ${right.index})',
    IntMultiply(:final left, :final right) =>
      '(.other 0 [${left.index}, ${right.index}])',
    StaticCall(target: _outside, :final arguments) =>
      '(.call ${_values(arguments)})',
    _ => throw StateError('Unexpected field reader operation: $op'),
  },
);
