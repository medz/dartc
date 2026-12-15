part of 'formal.dart';

/// A scalar method whose two field reads and product replace one ordinary
/// call. The caller still needs a word that was live across that call.
Future<void> _checkLeaves(String lean, String bin) async {
  final out = StringBuffer(
    'import dartc.optimize.leaf\nimport dartc.optimize.reader\nimport dartc.optimize.initialization\nopen leaf mir\n',
  );
  _rewrote(await _checkInitializers(out), 'inlined initializers');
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
    final owner = i.isOdd ? (library: 'consumer', name: 'caller') : _self;
    final caller = MirFunction(owner, [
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
      verifyMir(f, .libraryOptimization, {_outside: 1, owner: 2}, closed: true);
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
  final scaled = _scaledCode(out), indexed = _indexedCode(out);
  _rewrote(scaled, 'scaled address selection');
  _rewrote(indexed, 'indexed loads');
  final products = _fieldCode(out, multiply: true);
  _rewrote(products, 'memory operands of IMUL');
  _classTags(out);
  final projections = _taggedReaders(out);
  final file = File('$lean/.lake/Leaves.lean')..writeAsStringSync('$out');
  await _run(['$bin/lake', 'env', '$bin/lean', file.path], lean);
  stdout.writeln(
    'Lean accepts $checked inlined field readers, $projections tag dispatches, '
    '$scaled scaled addresses, $indexed indexed loads and $products field products.',
  );
}

String _leafMir(MirFunction f, {Declaration call = _outside}) => _leanBlocks(
  f,
  (op) => switch (op) {
    ReadField(:final receiver, :final field, reference: false) =>
      '(.read ${receiver.index} $field)',
    IntAdd(:final left, :final right) => '(.add ${left.index} ${right.index})',
    IntMultiply(:final left, :final right) =>
      '(.other 0 [${left.index}, ${right.index}])',
    IntSubtract() => '(.other 1 ${_values(mirInputs(op))})',
    ClassTag(:final receiver, :final pair) =>
      '(.other 2 ${[
        receiver.index,
        if (pair != null) ...[pair.$1, pair.$2],
      ]})',
    IntLess() => '(.other 3 ${_values(mirInputs(op))})',
    IntLiteral(:final value) => '(.lit $value)',
    ReadTaggedField(
      :final receiver,
      :final boundary,
      :final below,
      :final otherwise,
      :final pair,
    ) =>
      '(.other 4 ${[
        receiver.index,
        boundary,
        below,
        otherwise,
        if (pair != null) ...[pair.$1, pair.$2],
      ]})',
    ConstructRecord(:final fields) => '(.frame ${_values(fields)})',
    ProjectRecord(:final record, :final index) =>
      '(.other 6 [${record.index}, $index])',
    StaticCall(:final target, :final arguments) when target == call =>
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
  (int, int)? pair,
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
        (v(1), ClassTag(v(0), pair: pair)),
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

void _classTags(StringBuffer out) {
  const shapes = [(null, 0), (1, 2), (2, 2), (1, 1), (null, 0), (1, 1), (2, 0)];
  final families = [
    for (final (parent, fields) in shapes) (parent ?? 0, fields),
  ];
  void check(List<int> order, bool ok) => out.writeln(
    'example : reader.tags $families $order = $ok := by decide +kernel',
  );
  final ordered = ClassTag.order(shapes);
  check(ordered, true);
  check([...ordered]..[1] = ordered[3], false);
  check(List.generate(ordered.length, (i) => i), false);
}

int _taggedReaders(StringBuffer out) {
  var checked = 0;
  for (final combine in [IntAdd.new, IntSubtract.new, IntMultiply.new]) {
    for (final (key, first, below, above, pair, scaled) in [
      (2, 0, 1, 0, null, false),
      (17, 2, 2, 7, null, false),
      (2, 0, 1, 0, (1, 2), true),
      (2, 0, 0, 1, (1, 2), true),
      (7, 2, 4, 1, (3, 9), true),
      (9, 0, 1, 0, (6, 9), false),
      (10, 0, 0, 1, (9, 10), false),
    ]) {
      final source = _dispatchReader(key, first, below, above, combine, pair);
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
      final checker = scaled ? 'projects' : 'lowers';
      out
        ..writeln(
          'example : reader.accepts $before $after = true := by decide +kernel',
        )
        ..writeln(
          'example : reader.$checker $after $lowered = true := by decide +kernel',
        );
      if (scaled && checked == 2) {
        final different = after.replaceFirst(', 1, 2]', ', 1, 3]');
        final wrong = lowered.replaceFirst('(.lit (8))', '(.lit (4))');
        out
          ..writeln(
            'example : reader.accepts $before $different = false := by decide +kernel',
          )
          ..writeln(
            'example : reader.projects $after $wrong = false := by decide +kernel',
          )
          ..writeln(
            'example : reader.projects $different $lowered = false := by decide +kernel',
          );
      }
      if (checked == 0) {
        final wide = _leanBlocks(
          code,
          (op) => switch (op) {
            LoadWord(:final address, width: .word32, offset: 0) =>
              '(.read ${address.index} 0)',
            _ => _readerWord(op),
          },
        );
        out.writeln(
          'example : reader.$checker $after $wide = false := by decide +kernel',
        );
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
  LoadWord(:final address, width: .word32, offset: 0) =>
    '(.other 7 [${address.index}])',
  LoadWord(:final address, width: .word, :final offset) =>
    '(.read ${address.index} $offset)',
  ConstI64(:final bits) => '(.lit ($bits))',
  AddI64(:final left, :final right) => '(.add ${left.index} ${right.index})',
  MulI64() => '(.other 0 ${_values(operandsOf(op))})',
  SubI64() => '(.other 1 ${_values(operandsOf(op))})',
  SignedLessI64() => '(.other 3 ${_values(operandsOf(op))})',
  SelectI64() => '(.other 5 ${_values(operandsOf(op))})',
  SubProductI64() => '(.other 6 ${_values(operandsOf(op))})',
  _ => throw StateError('Unexpected field reader word: $op'),
};

/// Subtract an immediate multiple of the tag from the object argument.
int _scaledCode(StringBuffer out) {
  var count = 0;
  for (final target in Target.values) {
    final a64 = target.architecture == .arm64;
    for (final factor in [
      1,
      2,
      4,
      8,
      16,
      64,
      128,
      256,
      for (final stride in [1, 2, 4, 8, 16, 32, 256]) -stride,
      if (!a64) ...[-2147483647, -129, -128, 127, 2147483648],
    ]) {
      final f = WordBuilder(_self), b = f.block(2);
      final [p, tag] = b.parameters;
      b.end = Return(b.add(SubProductI64(p, tag, b.number(factor))));
      final body = f.finish();
      verifyLir(body, {_self: 2});
      String name(Declaration d) => d.name;
      final bytes = a64
          ? arm.compileFunction(body, _self.name, name).code
          : compileFunction(body, _self.name, name).code;
      final List<int> code = a64 ? Uint32List.sublistView(bytes) : bytes;
      void check(List<int> words, bool ok) => out.writeln(
        'example : reader.selects $a64 $words ($factor) = $ok := by decide +kernel',
      );
      check(code, true);
      if (factor.abs() == 8) {
        check([...code]..[a64 ? 0 : 3] ^= a64 ? 1024 : 64, false);
        check([...code]..[a64 ? 0 : 2] ^= 1, false);
      }
      count++;
    }
  }
  return count;
}

/// Use either the argument register or the tag loaded into the result.
int _indexedCode(StringBuffer out) {
  var count = 0;
  for (final factor in [-1, -8]) {
    final f = WordBuilder(_self), b = f.block(2);
    final [p, tag] = b.parameters;
    final at = b.add(SubProductI64(p, tag, b.number(factor)));
    b.end = Return(b.add(LoadWord(at, .word)));
    final body = f.finish();
    verifyLir(body, {_self: 2});
    final bytes = arm.compileFunction(body, _self.name, (d) => d.name).code;
    final code = Uint32List.sublistView(bytes);
    void check(List<int> words, bool ok) => out.writeln(
      'example : reader.armLoad $words ($factor) = $ok := by decide +kernel',
    );
    check(code, true);
    check([...code]..[0] ^= 1 << 12, false);
    check([...code]..[0] ^= 1 << 16, false);
    count++;
  }
  return count + _fieldCode(out, multiply: false);
}

int _fieldCode(StringBuffer out, {required bool multiply}) {
  final checker = multiply ? 'multiplies' : 'loads';
  final cases = [
    for (final width in [AccessWidth.word32, AccessWidth.word, null])
      for (final (scale, offset) in [(1, 0), (2, -8), (4, 128), (8, 24)])
        for (final factor in [scale, -scale]) (width, factor, offset),
    if (multiply)
      for (final offset in [0, 127, -129]) (null, 0, offset),
  ];
  for (final (width, factor, offset) in cases) {
    final f = WordBuilder(_self),
        b = f.block(width != null || factor == 0 ? 1 : 2);
    final p = b.parameters.first;
    final x = multiply ? b.add(LoadWord(p, .word, 8)) : null;
    final tag = width == null ? b.parameters.last : b.add(LoadWord(p, width));
    final at = factor == 0 ? p : b.add(SubProductI64(p, tag, b.number(factor)));
    final y = b.add(LoadWord(at, .word, offset));
    b.end = Return(
      x == null ? y : b.add(factor > 0 ? MulI64(y, x) : MulI64(x, y)),
    );
    final body = f.finish();
    verifyLir(body, {_self: b.parameters.length});
    final bytes = compileFunction(body, _self.name, (d) => d.name).code;
    void check(List<int> code, bool ok) => out.writeln(
      'example : reader.$checker $code ${width?.bytes ?? 0} ($factor) ($offset) = $ok := by decide +kernel',
    );
    check(bytes, true);
    if (factor == 8) {
      if (width == .word32) {
        check([...bytes]..insert(multiply ? 4 : 0, 0x48), false);
      }
      if (multiply) check([...bytes]..[bytes.length - 5] ^= 1, false);
      check([...bytes]..[bytes.length - 3] ^= 64, false);
      check([...bytes]..[bytes.length - 2] ^= 8, false);
      check([...bytes]..[5] ^= 1, false);
    }
  }
  return cases.length;
}
