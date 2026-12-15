part of 'formal.dart';

LirFunction _fieldWriter(
  int base,
  int offset,
  int n,
  int start,
  int delta, {
  bool managed = true,
  bool floating = false,
  int stop = -1,
}) {
  const id = (library: 'formal', name: 'fields');
  final f = WordBuilder(id), b = f.block(6), p = b.parameters;
  for (var i = 0; i < n; i++) {
    final value = b.number(start + i * delta);
    if (i == stop) b.add(RetainReference(p[base]));
    b.add(StoreWord(p[base], value, .word, offset + 8 * i));
  }
  b.end = Return(p.first);
  final body = f.finish(
    signature: CallSignature(
      references: {if (managed) base},
      returnsReference: managed && base == 0,
      doubles: {if (floating) 5},
    ),
  );
  verifyLir(body, {id: 6});
  return body;
}

int _wordSeries(StringBuffer out) {
  // Independent expected writes from the input operations, in order.
  // Do not use the emitter's chosen base, step or loop count.
  var count = 0;
  for (final (base, offset, n, a, d) in [
    (0, 16, 96, 0, 1),
    (1, 8, 32, 42, 0),
    (2, 0, 40, -1, 3),
    (3, 120, 48, 0x7fffffffffffffff, 3),
    (4, 128, 56, 0x123456789abcdef, 0x7766554433221100),
    (5, 4088, 64, 1024, -7),
  ]) {
    final body = _fieldWriter(base, offset, n, a, d);
    final defs = body.blocks.single.definitions;
    final writes = <(int, BigInt)>[];
    for (var i = 0; i < defs.length; i += 2) {
      final (value, literal) = defs[i];
      final store = defs[i + 1].$2;
      if (literal is! ConstI64 ||
          store is! StoreWord ||
          store.width != .word ||
          store.address != body.parameters[base] ||
          store.value != value) {
        throw StateError('Expected a literal field write.');
      }
      writes.add((store.offset, BigInt.from(literal.bits).toUnsigned(64)));
    }
    final words = Uint32List.sublistView(
      arm.compileFunction(body, body.declaration.name, (d) => d.name).code,
    );
    final bytes = compileFunction(
      body,
      body.declaration.name,
      (d) => d.name,
    ).code;
    void check(List<int> arm, List<int> x64, bool ok) => out.writeln(
      'example : series.check $arm $x64 $base $writes = $ok := by decide +kernel',
    );
    check(words, bytes, true);
    count++;
    if (base == 0) {
      // Shift both complete loops by a word. Agreement between the two
      // instruction streams alone cannot detect the wrong stores.
      check([...words]..[6] ^= 8 << 10, [...bytes]..[49] ^= 8, false);
      for (final (i, bit) in [(6, 5), (7, 5), (8, 0), (9, 16), (17, 5)]) {
        check([...words]..[i] ^= 1 << bit, bytes, false);
      }
      for (final back in [2, 4, 12, 17, 46]) {
        check(words, [...bytes]..[bytes.length - back] ^= 1, false);
      }
      out.writeln(
        'example : series.check $words $bytes $base '
        '${writes.skip(1).toList()} = false := by decide +kernel',
      );
    }
  }
  for (final (body, groups) in [
    (_fieldWriter(0, 0, 100, 1, 2, managed: false), 0),
    (_fieldWriter(0, 0, 100, 1, 2, floating: true), 0),
    (_fieldWriter(0, 0, 100, 1, 2, stop: 31), 0),
    (_fieldWriter(0, 0, 100, 1, 2, stop: 47), 5),
    (_fieldWriter(0, 0, 100, 1, 2), 12),
  ]) {
    final defs = body.blocks.single.definitions;
    if ((Allocation(body).wordSeries(defs, 0)?.groups ?? 0) != groups) {
      throw StateError('Combined stores across an invalid boundary.');
    }
  }
  return count;
}
