part of 'formal.dart';

Future<void> _checkText(StringBuffer out) async {
  final source = await _userMir('test/collection/conditions.dart');
  final trees = await _userMir('bench/programs/trees.dart');
  final [line] = [
    for (final f in trees.values)
      for (final block in f.blocks)
        for (final (_, op) in block.definitions)
          if (op is IntegerText) op,
  ];
  // Exercise the literals actually selected at the historical source site.
  _textTrace(out, const ['', ' ', ''], [4, 2031616], line.literals);
  _textTrace(out, const ['从', '到', '。'], [-0x8000000000000000, 0]);
  _textTrace(out, const ['', '', ''], [-1, 0x7fffffffffffffff]);
  final rand = Random(364);
  const fragments = ['', ' ', 'a\u0000', '二', 'abcdefghij012345', '🙂'];
  for (var i = 0; i < 32; i++) {
    final inputs = [
      for (var k = 0; k <= i % 4; k++)
        (rand.nextInt(1 << 32) << 32) | rand.nextInt(1 << 32),
    ];
    final parts = [
      for (var j = 0; j <= inputs.length; j++)
        fragments[rand.nextInt(fragments.length)],
    ];
    _textTrace(out, parts, inputs);
  }
  _decisionTraces(out, source);
  _sourceFrames(out, [...source.values, ...trees.values]);
}

void _textTrace(
  StringBuffer out,
  List<String> parts,
  List<int> xs, [
  List<String>? literals,
]) {
  const id = (library: 'expressions', name: 'render');
  final params = List.generate(xs.length, ValueId.new);
  final value = ValueId(xs.length);
  final f = MirFunction(id, [
    BasicBlock(BlockId(0), params, [
      (value, IntegerText(literals ?? parts, params)),
    ], Return(value)),
  ]);
  final body = f.lower();
  verifyLir(body, {decimalText: 2});
  final [size] = [
    for (final (_, op) in body.blocks.single.definitions)
      if (op is StackSpace) op.bytes,
  ];
  final m = _HeapTrace(4, false);
  m.code[id] = body;
  m.code[decimalText] = formatDecimal();
  final base = _HeapTrace.frame - size;
  for (var i = 0; i < size; i++) {
    m.store(base + i, 255, 1);
  }
  List<int> bytes(int at) => [
    for (var i = 0; i < m.load(at); i++) m.load(at + 8 + i, 1),
  ];
  final digits = <List<int>>[], writes = <(int, int)>[];
  m.observeWrite = (at, n) => writes.add((at - base, n));
  m.afterCall = (target, args, result) {
    if (target == decimalText) digits.add(bytes(result));
  };
  final view = m.call(id, xs);
  final actual = bytes(view);
  final inputs = parts.map((s) => utf8.encode(s)).toList();
  final values = xs.map((n) => BigInt.from(n).toUnsigned(64)).toList();
  final produced = digits.reversed.toList();
  void check(List<int> text, int offset, List<(int, int)> stores, bool ok) {
    out.writeln(
      'example : interpolation.accepts $inputs $values $produced '
      '$text $size $offset $stores = $ok := by decide +kernel',
    );
  }

  check(actual, view - base, writes, true);
  if (literals != null) {
    check(actual.reversed.toList(), view - base, writes, false);
    check(actual, view - base + 1, writes, false);
    check(actual, view - base, [...writes, (size - 1, 2)], false);
  }
}

void _decisionTraces(StringBuffer out, Map<Declaration, MirFunction> source) {
  MirFunction named(String name) =>
      source.values.singleWhere((f) => f.declaration.name == name);
  final gate = named('gate'), select = named('select'), shift = named('shift');
  final m = _HeapTrace(1, true);
  final seen = <int>[];
  m.afterCall = (target, args, result) {
    if (target == gate.declaration) seen.add(args.single);
  };
  for (final optimize in [false, true]) {
    for (final f in [gate, select, shift]) {
      m.code[f.declaration] = (optimize ? f.optimize() : f).lower();
    }
    for (final x in [-1, 1, 3]) {
      for (final y in [2, 3]) {
        seen.clear();
        final r = m.call(select.declaration, [x, y]);
        void choice(List<int> trace, bool ok) => out.writeln(
          'example : interpolation.choice ($x) ($y) $trace ($r) = '
          '$ok := by decide +kernel',
        );
        choice(seen, true);
        choice([...seen, y], false);
      }
    }
    for (final x in [-0x8000000000000000, -1, 3, 0x7fffffffffffffff]) {
      for (final n in [-1, 0, 1, 62, 63, 64, 65, 0x7fffffffffffffff]) {
        final r = m.call(shift.declaration, [x, n]);
        out.writeln(
          'example : interpolation.shift ($x) ($n) ($r) = true := by decide +kernel',
        );
      }
    }
  }
  out.writeln(
    'example : interpolation.shift 3 64 3 = false := by decide +kernel',
  );
}

// Materialize frames in both instruction sets, independently of the
// estimate used when a typed catch relies on bounded stack consumption.
void _sourceFrames(StringBuffer out, Iterable<MirFunction> bodies) {
  var tighter = 0;
  for (final f in bodies) {
    for (final mir in [f, f.optimize()]) {
      final body = mir.lower(literal: (_) => 'lit', symbol: (d) => d.name);
      final bound = wordServiceFrameBound(body);
      if (bound < integerFrameBound(body)) tighter++;
      for (final unit in [1, 4]) {
        final (actual, _) = _emittedFrame(body, unit, false);
        out.writeln(
          'example : scalars.valid (.call ⟨$bound, 0⟩ ⟨0, 0⟩ $actual) = '
          'true := by decide +kernel',
        );
      }
    }
  }
  _rewrote(tighter, 'word-only source frames');
}
