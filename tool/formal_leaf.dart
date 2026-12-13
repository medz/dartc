part of 'formal.dart';

/// A scalar method whose two field reads and product replace one ordinary
/// call. The caller still needs a word that was live across that call.
Future<void> _checkLeaves(String lean, String bin) async {
  final out = StringBuffer(
    'import dartc.optimize.leaf\nimport dartc.optimize.reader\nopen leaf mir\n',
  );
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
  final projections = _taggedReaders(out);
  final file = File('$lean/.lake/Leaves.lean')..writeAsStringSync('$out');
  await _run(['$bin/lake', 'env', '$bin/lean', file.path], lean);
  stdout.writeln(
    'Lean accepts $checked inlined field readers and $projections tag dispatches.',
  );
}

String _leafMir(MirFunction f) => _leanBlocks(
  f,
  (op) => switch (op) {
    ReadField(:final receiver, :final field, reference: false) =>
      '(.read ${receiver.index} $field)',
    IntAdd(:final left, :final right) => '(.add ${left.index} ${right.index})',
    IntMultiply(:final left, :final right) =>
      '(.other 0 [${left.index}, ${right.index}])',
    IntSubtract() => '(.other 1 ${_values(mirInputs(op))})',
    ClassTag() => '(.other 2 ${_values(mirInputs(op))})',
    IntLess() => '(.other 3 ${_values(mirInputs(op))})',
    IntLiteral(:final value) => '(.lit $value)',
    ReadTaggedField(
      :final receiver,
      :final boundary,
      :final below,
      :final otherwise,
    ) =>
      '(.other 4 ${[receiver.index, boundary, below, otherwise]})',
    StaticCall(target: _outside, :final arguments) =>
      '(.call ${_values(arguments)})',
    _ => throw StateError('Unexpected field reader operation: $op'),
  },
);

/// Project only the selected field. The alternate object can be shorter.
MirFunction _dispatchReader(
  int key,
  int first,
  int below,
  int above,
  MirOp Function(ValueId, ValueId) combine,
) {
  const v = ValueId.new;
  BasicBlock<MirOp> arm(int id, int start, int field) {
    final a = v(start), b = v(start + 1), c = v(start + 2);
    return BasicBlock(BlockId(id), [], [
      (a, ReadField(v(0), first)),
      (b, ReadField(v(0), field)),
      (c, combine(a, b)),
    ], Jump(Edge(const BlockId(3), [c])));
  }

  return MirFunction(_self, [
    BasicBlock(
      const BlockId(0),
      [v(0)],
      [
        (v(1), ClassTag(v(0))),
        (v(2), IntLiteral(key)),
        (v(3), IntLess(v(1), v(2))),
      ],
      Branch(v(3), Edge(const BlockId(1)), Edge(const BlockId(2))),
    ),
    arm(1, 4, below),
    arm(2, 7, above),
    BasicBlock(const BlockId(3), [v(10)], [], Return(v(10))),
  ], signature: const CallSignature(references: {0}));
}

int _taggedReaders(StringBuffer out) {
  var checked = 0;
  for (final combine in [IntAdd.new, IntSubtract.new, IntMultiply.new]) {
    for (final (key, first, below, above) in [(2, 0, 1, 0), (17, 2, 2, 7)]) {
      final source = _dispatchReader(key, first, below, above, combine);
      final body = LeafInliner({_self: source})
          .inline(source, maxValues: source.valueLimit);
      for (final f in [source, body]) {
        verifyMir(f, .libraryOptimization, {_self: 1}, closed: true);
      }
      final code = body.lower();
      verifyLir(code, {});
      final before = _leafMir(source);
      final after = _leafMir(body);
      final lowered = _leanBlocks(code, _readerWord);
      out
        ..writeln(
          'example : reader.accepts $before $after = true := by decide +kernel',
        )
        ..writeln(
          'example : reader.lowers $after $lowered = true := by decide +kernel',
        );
      if (checked == 0) {
        final reversed = after.replaceFirst(
          ' $key, $below, $above]',
          ' $key, $above, $below]',
        );
        final broken = lowered.replaceFirst('(.lit (8))', '(.lit (0))');
        out
          ..writeln(
            'example : reader.accepts $before $reversed = false := by decide +kernel',
          )
          ..writeln(
            'example : reader.lowers $after $broken = false := by decide +kernel',
          );
      }
      checked++;
    }
  }
  return checked;
}

String _readerWord(WordOp op) => switch (op) {
  LoadWord(:final address, width: .word, :final offset) =>
    '(.read ${address.index} $offset)',
  ConstI64(:final bits) => '(.lit ($bits))',
  AddI64(:final left, :final right) => '(.add ${left.index} ${right.index})',
  MulI64() => '(.other 0 ${_values(operandsOf(op))})',
  SubI64() => '(.other 1 ${_values(operandsOf(op))})',
  SignedLessI64() => '(.other 3 ${_values(operandsOf(op))})',
  SelectI64() => '(.other 5 ${_values(operandsOf(op))})',
  _ => throw StateError('Unexpected field reader word: $op'),
};
