part of 'formal.dart';

/// Compare the byte count at the actual allocation with the original
/// element count and all uses. No flag supplied by lowering selects it.
void _packedPlan(StringBuffer out, MirFunction f, {required bool compact}) {
  final (array, creation) = [
    for (final b in f.blocks)
      for (final d in b.definitions)
        if (d.$2 is NewByteList) d,
  ].single;
  final length = (creation as NewByteList).length;
  final body = f.lower(literal: (s) => s);
  final words = {
    for (final b in body.blocks)
      for (final (id, op) in b.definitions) id: op,
  };
  final call = words[array] as CallDirect;
  if (call.target != allocateBytes || !call.collects) {
    throw StateError('Missing array reservation');
  }
  final count = call.arguments.last;
  if (compact) {
    final scale = words[count] as UnsignedDivideI64;
    final bias = words[scale.left] as AddI64;
    if (bias.left != length ||
        (words[bias.right] as ConstI64).bits != 7 ||
        (words[scale.right] as ConstI64).bits != 8) {
      throw StateError('Invalid packed length');
    }
  } else if (count != length) {
    throw StateError('Changed a visible byte address');
  }
  final encode = _byteEncoding(f);
  void check(String graph, bool ok) => out.writeln(
    'example : packed.privateArray $graph ${array.index} ${length.index} = $ok := by decide +kernel',
  );
  check(_leanBlocks(f, encode), compact);
  if (compact) {
    String wrong(MirOp op) => op is ScanBytes
        ? encode(ScanBytes(op.list, op.start, op.length, false))
        : encode(op);
    check(_leanBlocks(f, wrong), false);
  }
}

MirFunction _flagsBody(
  int bit, {
  bool individual = false,
  bool successor = false,
}) {
  const v = ValueId.new;
  final length = successor ? v(16) : v(0);
  return MirFunction(
    (library: 'packed', name: 'flags'),
    [
      BasicBlock(
        BlockId(0),
        [v(0), v(1), v(2), v(3), v(4)],
        [
          (v(6), IntLiteral(0)),
          (v(7), IntLiteral(1)),
          if (successor) (length, IntAdd(v(1), v(7))),
          (v(5), NewByteList(7, length)),
          if (bit == 0) (v(8), FillBits(v(5), v(6), v(1), v(7), 1)),
          (v(9), FillBits(v(5), v(2), v(1), v(3), bit)),
          if (individual) (v(10), WriteByte(v(5), v(2), v(6))),
          (v(11), ScanBytes(v(5), v(4), length, true)),
          (v(12), CountZeroBytes(v(5), v(4), length)),
          (v(13), IntLiteral(1024)),
          (v(14), IntMultiply(v(11), v(13))),
          (v(15), IntAdd(v(14), v(12))),
        ],
        Return(v(15)),
      ),
    ],
  );
}

void _packedTrace(
  StringBuffer out,
  LirFunction code,
  int bit,
  int n,
  int first,
  int step,
  int seek,
) {
  final m = _HeapTrace(4, false);
  m.code[code.declaration] = code;
  final accesses = <(int, int)>[];
  late int address;
  m.afterCall = (target, args, result) {
    if (target != allocateBytes) return;
    address = result;
    final base = address + heapFormat.payload;
    void record(int at, int bytes) => accesses.add((at - base, bytes));
    m.observeWrite = record;
    m.observeBytes = (_, at, bytes) => record(at, bytes);
  };
  final result = m.call(code.declaration, [n, n - 1, first, step, seek]);
  final bytes = m.load(address + heapFormat.count);
  final words = [
    for (var i = 0; i < n; i += 64)
      BigInt.from(m.load(address + heapFormat.payload + i ~/ 8)).toUnsigned(64),
  ];
  final data = <Object>[bytes, words, accesses, result ~/ 1024, result % 1024];
  void check(List<Object> t, bool ok) => out.writeln(
    'example : packed.agrees $n $first $step $seek ${bit == 1} ⟨${t.join(', ')}⟩ = $ok := by decide +kernel',
  );
  check(data, true);
  if (n == 129) {
    check([...data]..[0] = n, false);
    check([...data]..[1] = ([...words]..[0] = words[0] ^ BigInt.one), false);
    check([...data]..[2] = [...accesses, (24, 8)], false);
    check([...data]..[3] = n + 1, false);
    check([...data]..[4] = n + 1, false);
  }
}

void _packedTraces(StringBuffer out) {
  _packedPlan(out, _flagsBody(1, individual: true), compact: false);
  for (final bit in [0, 1]) {
    final f = _flagsBody(bit, successor: bit == 1);
    verifyMir(f, .functionOptimization, const {});
    _packedPlan(out, f, compact: true);
    final code = f.lower();
    verifyLir(code, {allocateBytes: 2});
    for (final n in [0, 1, 7, 8, 9, 63, 64, 65, 127, 128, 129]) {
      _packedTrace(out, code, bit, n, 0, 1, n ~/ 2);
    }
    // A partial last word may contain only padding after the start.
    for (final n in [63, 64, 65]) {
      _packedTrace(out, code, bit, n, 0, 3, n);
    }
    for (final step in [
      2,
      3,
      4,
      7,
      8,
      11,
      28,
      29,
      55,
      56,
      57,
      63,
      64,
      65,
      127,
      256,
    ]) {
      _packedTrace(out, code, bit, 159, step % 8, step, step % 65);
    }
  }
}
