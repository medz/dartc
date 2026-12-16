part of 'formal.dart';

Future<void> _checkIsa(String lean, String bin) async {
  final out = StringBuffer(
    'import dartc.isa.encoding\nimport dartc.isa.heap\nimport dartc.isa.bytes\n'
    'import dartc.isa.quotient\nimport dartc.isa.updates\n'
    'import dartc.isa.unsigned\nimport dartc.isa.population\n'
    'import dartc.isa.series\nimport dartc.isa.returns\nopen encoding\n',
  );
  final random = Random(363);
  final heap =
      _heapWords(out) + _heapBases(out) + _arenaTest(out) + _bitOperations(out);
  _rewrote(_shiftArguments(out), 'x64 shift operands across a tail call');
  _rewrote(heap, 'heap memory instructions');
  _rewrote(_byteInstructions(out, random), 'indexed byte instructions');
  _rewrote(_unsignedComparisons(out), 'unsigned comparisons');
  _rewrote(_returnFrames(out), 'native register saves and shared exits');
  _rewrote(_wordSeries(out), 'consecutive field stores');
  _rewrote(_clearedWords(out), 'x64 initialization stores');
  _rewrote(_updates(out), 'word updates and bit masks');
  _rewrote(_populationInstructions(out), 'word populations');
  _rewrote(await _orderedBlocks(out), 'loop placement');
  final logical = _logical(out, random) + _logicalOperands(out);
  final arm = _armBranches(out, random);
  final x86 = _x86Branches(out, random);
  final addresses = _addresses(out, random);
  final quotients = _quotients(out);
  _rewrote(quotients, 'signed constant division');
  _rewrote(logical, 'A64 logical immediates');
  _rewrote(arm, 'Arm64Assembler.finish');
  _rewrote(x86, 'X64Assembler.finish');
  _rewrote(addresses, 'X64Assembler.lea');
  final file = File('$lean/.lake/Encoding.lean')..writeAsStringSync('$out');
  await _run(['$bin/lake', 'env', '$bin/lean', file.path], lean);
  stdout.writeln(
    'Lean accepts $logical masks, $arm A64 and $x86 x86-64 branches, '
    '$addresses effective addresses, $quotients pairs of signed divisions '
    'and $heap heap instructions.',
  );
}

int _quotients(StringBuffer out) {
  var count = 0;
  for (final d in [
    3,
    5,
    7,
    11,
    40,
    50,
    60,
    100,
    127,
    129,
    0x30000,
    0x7fffffff,
  ]) {
    final (m, k) = reciprocal(d)!;
    final a = Arm64Assembler()
      ..constant(14, d)
      ..sdiv(7, 19, 14)
      ..msub(0, 7, 14, 19)
      ..asrImmediate(1, 0, 63);
    if (Arm64Assembler.maskOf(d) != null) {
      a.andImmediate(1, 1, d);
    } else {
      a
        ..constant(14, d)
        ..and(1, 1, 14);
    }
    a.add(0, 0, 1);
    final words = ByteData.sublistView(a.finish().text.bytes);
    final arm = [
      for (var i = 0; i < words.lengthInBytes; i += 4)
        words.getUint32(i, .little),
    ];
    X64Assembler prepare() => X64Assembler()
      ..constant(11, d)
      ..mov(0, 12)
      ..mov(10, 2);
    final x = prepare()
      ..cqo()
      ..idiv(11);
    final factor = BigInt.from(m).toUnsigned(64);
    out.writeln(
      'example : quotient.accepts $d $factor $k '
      '$arm ${x.finish().text.bytes} = true := by decide +kernel',
    );
    for (final gap in [
      0,
      8,
      if (d == 3) ...[121, 128],
    ]) {
      final overflow = CodeLabel(), done = CodeLabel();
      final checked = prepare()
        ..binaryImmediate(.cmp, 11, -1)
        ..jumpIf(.equal, overflow)
        ..cqo()
        ..idiv(11);
      if (gap > 0) checked.jump(done);
      checked.bind(overflow);
      for (var i = 0; i < gap; i++) {
        checked.breakpoint();
      }
      checked.bind(done);
      final code = checked.finish().text.bytes;
      final test = 'example : quotient.guarded $d $gap';
      out.writeln('$test $code = true := by decide +kernel');
      if (gap == 8 && d == 3) {
        for (final i in [18, 19, code.length - gap - 8]) {
          final changed = [...code]..[i] ^= 1;
          out.writeln('$test $changed = false := by decide +kernel');
        }
      }
    }
    count++;
  }
  return count;
}

int _addresses(StringBuffer out, Random random) {
  var count = 0;
  for (final base in [0, 4, 5, 9, 12, 13, 15]) {
    for (final offset in [-0x80000000, -129, -128, 0, 127, 128, 0x7fffffff]) {
      for (final index in [null, 1, 12]) {
        final d = random.nextInt(16),
            shift = index == null ? 0 : random.nextInt(4);
        final address = Memory(
          base,
          offset: offset,
          index: index,
          shift: shift,
        );
        final a = X64Assembler()..lea(d, address);
        final i = index == null ? 'none' : 'some $index';
        out.writeln(
          'example : address ${a.finish().text.bytes} $d '
          '⟨$base, $i, $shift, $offset⟩ = true := by decide +kernel',
        );
        count++;
      }
    }
  }
  return count;
}

int _logical(StringBuffer out, Random random) {
  var count = 0;
  for (final size in [2, 4, 8, 16, 32, 64]) {
    for (final length in {1, size - 1, 1 + random.nextInt(size - 1)}) {
      var bits = 0;
      for (var i = 0; i < 64; i += size) {
        bits |= ((1 << length) - 1) << i;
      }
      for (final r in {0, 1, size - 1, random.nextInt(size)}) {
        final mask = bits >>> r | bits << (64 - r);
        final d = random.nextInt(31), n = random.nextInt(31);
        final a = Arm64Assembler()
          ..andImmediate(d, n, mask)
          ..orrImmediate(d, n, mask)
          ..eorImmediate(d, n, mask);
        final words = ByteData.sublistView(a.finish().text.bytes);
        for (final (i, op) in ['band', 'bor', 'xor'].indexed) {
          out.writeln(
            'example : logical ${words.getUint32(i * 4, .little)} $d $n .$op '
            '(BitVec.ofInt 64 ($mask)) = true := by decide +kernel',
          );
          count++;
        }
      }
    }
  }
  return count;
}

void _padding(StringBuffer out, int op, int length, Iterable<int> words) {
  final runs = <(int, int)>[];
  for (final x in words) {
    if (runs.isNotEmpty && runs.last.$1 == x) {
      runs.last = (x, runs.last.$2 + 1);
    } else {
      runs.add((x, 1));
    }
  }
  out.writeln('example : pad $op $length $runs = true := by decide +kernel');
}

int _armBranches(StringBuffer out, Random random) {
  var count = 0;
  for (final gap in [
    0,
    1,
    4093,
    262140,
    for (var i = 0; i < 12; i++) random.nextInt(256),
  ]) {
    final start = CodeLabel(), end = CodeLabel();
    final a = Arm64Assembler()
      ..bind(start)
      ..jumpIf(.eq, end, holds: false)
      ..jumpIfZero(5, end);
    for (var i = 0; i < gap; i++) {
      a.ret();
    }
    a
      ..jump(start)
      ..bind(end)
      ..jumpIfZero(7, start, isZero: false);
    final last = (gap + 3) * 4;
    final text = a.finish({'end': end.offset, 'start': start.offset}).text;
    final words = ByteData.sublistView(text.bytes);
    if (gap >= 4093) {
      _padding(
        out,
        0xd65f03c0,
        gap,
        Iterable.generate(gap, (i) => words.getUint32((i + 2) * 4, .little)),
      );
    }
    for (final (pc, op, target, name) in [
      (0, 0x54000001, last, 'end'),
      (4, 0xb4000005, last, 'end'),
      (last - 4, 0x14000000, 0, 'start'),
      (last, 0xb5000007, 0, 'start'),
    ]) {
      out.writeln(
        'example : branch (arm $pc $op ${words.getUint32(pc, .little)}) '
        '$target ${text.symbols[name]} = true := by decide +kernel',
      );
      count++;
    }
  }
  return count;
}

/// The second jump may widen the first. Compute their spans from the gaps,
/// independently of the assembler's map, including a fixed-width local call.
int _x86Branches(StringBuffer out, Random random) {
  var count = 0;
  for (final (lead, tail) in [
    (0, 0),
    (112, 0),
    (113, 0),
    (120, 117),
    (120, 118),
    (121, 0),
    (16381, 32769),
    for (var i = 0; i < 24; i++) (random.nextInt(200), random.nextInt(200)),
  ]) {
    final start = CodeLabel(), middle = CodeLabel(), end = CodeLabel();
    final a = X64Assembler()
      ..bind(start)
      ..jumpIf(.equal, middle);
    for (var i = 0; i < lead; i++) {
      a.nop();
    }
    a
      ..jump(end)
      ..callLabel(start)
      ..bind(middle)
      ..call('external');
    for (var i = 0; i < tail; i++) {
      a.nop();
    }
    a
      ..bind(end)
      ..jumpIf(.equal, start, holds: false);
    final code = a.finish({'middle': middle.offset, 'end': end.offset});
    final text = code.text, bytes = text.bytes;
    final second = 5 + 5 + tail <= 127 ? 2 : 5;
    final first = lead + second + 5 <= 127 ? 2 : 6;
    final at = first + lead, mid = at + second + 5, last = mid + 5 + tail;
    int mapped(int pc) => code.finalOffset?.call(pc) ?? pc;
    if (lead > 16380) {
      _padding(out, 0x90, lead, bytes.getRange(first, at));
      _padding(out, 0x90, tail, bytes.getRange(mid + 5, last));
    }
    for (final (pc, op, next, target, actual) in [
      (0, 0x74, first, mid, text.symbols['middle']!),
      (at, 0xeb, at + second, last, text.symbols['end']!),
      (at + second, 0xe8, mid, 0, mapped(start.offset)),
      (last, 0x75, bytes.length, 0, mapped(start.offset)),
    ]) {
      out.writeln(
        'example : branch (x86 $pc $op ${bytes.sublist(pc, next)}) '
        '$target $actual = true := by decide +kernel',
      );
      count++;
    }
    final r = text.relocations.single;
    out.writeln(
      'example : ${mapped(middle.offset)} = $mid ∧ ${mapped(end.offset)} = $last ∧ '
      '${r.offset} = ${mid + 1} ∧ "${r.kind.name}" = "call32" ∧ '
      '"${r.symbol}" = "external" := by decide +kernel',
    );
  }
  return count;
}

// The result replaces one argument of a tail call. RCX, the hardware
// shift count, is also the fourth argument in the target ABI.
int _shiftArguments(StringBuffer out) {
  const id = (library: 'formal', name: 'moveCount');
  const sink = (library: 'formal', name: 'receive');
  const registers = [7, 6, 2, 1];
  final cases = [
    for (final x in [0, 1, 3])
      for (final y in [1, 3])
        for (final d in [0, 1, 3]) (x, y, d),
  ];
  for (final (x, y, d) in cases) {
    final f = WordBuilder(id), b = f.block(registers.length);
    final args = [...b.parameters];
    args[d] = b.add(ShiftLeftI64(args[x], args[y]));
    b.end = Return(b.add(CallDirect(sink, args)));
    final body = f.finish();
    verifyLir(body, {id: 4, sink: 4});
    final text = compileFunction(body, id.name, (d) => d.name);
    final jump = text.relocations.single;
    if (jump.symbol != sink.name || jump.offset != text.code.length - 4) {
      throw StateError('Shift result did not reach the tail call');
    }
    void check(List<int> bytes, bool valid) => out.writeln(
      'example : heap_words.passesShift $bytes '
      '${registers[x]} ${registers[y]} ${registers[d]} = $valid := by decide +kernel',
    );
    final code = text.code;
    check(code, true);
    check([...code]..[code.indexOf(0xd3) + 1] ^= 1, false);
    if (d == y && d == 1) {
      // Overwrite the live fourth argument with the correct result.
      check([...code]..insertAll(jump.offset - 1, [0x48, 0x89, 0xf1]), false);
    }
  }
  return cases.length;
}

/// Passing a live index in RCX also checks the implicit operand of SHL.
int _bitOperations(StringBuffer out) {
  const id = (library: 'formal', name: 'occupancy');
  var count = 0;
  for (final live in [false, true]) {
    for (final kind in ['bor', 'band', 'xor', 'shift']) {
      final f = WordBuilder(id), b = f.block(live ? 4 : 2);
      final x = b.parameters.first, y = b.parameters.last;
      final key = b.add(switch (kind) {
        'bor' => OrI64(x, y),
        'band' => AndI64(x, y),
        'xor' => XorI64(x, y),
        _ => ShiftLeftI64(x, y),
      });
      b.end = Return(live ? b.add(AddI64(key, y)) : key);
      final body = f.finish();
      verifyLir(body, {id: b.parameters.length});
      String name(Declaration d) => d.name;
      final bytes = arm.compileFunction(body, id.name, name).code;
      final a64 = Uint32List.sublistView(bytes);
      final amd = compileFunction(body, id.name, name).code;
      void check(List<int> a, List<int> d, bool ok) => out.writeln(
        'example : heap_words.bits $a $d .$kind $live = $ok := by decide +kernel',
      );
      check(a64, amd, true);
      check([...a64]..[0] ^= 1 << 16, amd, false);
      check(a64, [...amd]..[kind == 'shift' && !live ? 8 : 5] ^= 8, false);
      count++;
    }
  }
  for (var bits = 1; bits <= 31; bits++) {
    for (final k in [(1 << bits) - 1, -1 << bits]) {
      final f = WordBuilder(id), b = f.block(1);
      b.end = Return(b.add(AndI64(b.parameters.single, b.number(k))));
      final body = f.finish();
      verifyLir(body, {id: 1});
      String name(Declaration d) => d.name;
      final a64 = Uint32List.sublistView(
        arm.compileFunction(body, id.name, name).code,
      );
      final amd = compileFunction(body, id.name, name).code;
      void check(List<int> a, List<int> d, bool ok) => out.writeln(
        'example : heap_words.masking $a $d (${BigInt.from(k).toUnsigned(64)}) = $ok := by decide +kernel',
      );
      check(a64, amd, true);
      check([...a64]..[0] ^= 1 << 10, amd, false);
      check(a64, [...amd]..[6] ^= 1, false);
      count++;
    }
  }
  return count;
}

int _heapWords(StringBuffer out) {
  const id = (library: 'formal', name: 'words');
  var total = 0;
  List<int> x64(LirFunction f) {
    verifyLir(f, {id: f.parameters.length});
    return compileFunction(f, id.name, (d) => d.name).code;
  }

  for (final trailing in [false, true]) {
    for (var n = 0; n < 6; n++) {
      final builder = WordBuilder(id), b = builder.block(n + 1);
      b.end = Return(
        b.add(CountZerosI64(b.parameters.last, trailing: trailing)),
      );
      final f = builder.finish();
      final amd = x64(f),
          a64 = arm.compileFunction(f, id.name, (d) => d.name).code;
      void check(List<int> a, List<int> x, bool ok) => out.writeln(
        'example : heap_words.counts $a $x $n $trailing = $ok := by decide +kernel',
      );
      check(a64, amd, true);
      if (n == 0) {
        check([...a64]..[0] ^= 32, amd, false);
        // Wrong value for zero, direction, condition and inversion mask.
        for (final i in [2, 8, 12, if (!trailing) 17]) {
          check(a64, [...amd]..[i] ^= 1, false);
        }
      }
      total++;
    }
  }
  final random = Random(364);
  for (final width in AccessWidth.values) {
    for (final offset in [0, 8, -128, 128, 65536]) {
      for (final n in [-0x80000000, random.nextInt(0x80000000), -1]) {
        final builder = WordBuilder(id), b = builder.block(1);
        final p = b.parameters.single;
        b.add(StoreWord(p, b.number(n), width, offset));
        b.end = Return(p);
        final code = x64(builder.finish());
        void check(List<int> bytes, bool ok) => out.writeln(
          'example : heap_words.writes $bytes ($offset) ${width.bytes} ($n) '
          '= $ok := by decide +kernel',
        );
        check(code, true);
        if (n == -1 && offset == 8) {
          for (final i in [3, code.length - 3, code.length - 2]) {
            check([...code]..[i] ^= 1, false);
          }
        }
        total++;
      }
    }
  }
  return total;
}

int _nullableLoads(StringBuffer out) {
  const id = (library: 'formal', name: 'nullable');
  var count = 0;
  for (final (link, field, missing) in [
    (8, 16, -1),
    (16, 8, -8),
    (32, 48, -65),
    (120, 112, -512),
  ]) {
    final f = WordBuilder(id);
    final b = f.block(1), miss = f.block(), read = f.block(), done = f.block(1);
    final p = b.add(LoadReference(b.parameters.single, link));
    b.end = Branch(b.add(EqualI64(p, b.number(0))), miss.edge(), read.edge());
    miss.end = Jump(done.edge([miss.number(missing)]));
    read.end = Jump(done.edge([read.add(LoadWord(p, .word, field))]));
    done.end = Return(done.parameters.single);
    final body = f.finish(signature: const CallSignature(references: {0}));
    verifyLir(body, {id: 1});
    final order = [
      for (final block in Allocation(body).layout()) block.id.index,
    ];
    final a = Uint32List.sublistView(
      arm.compileFunction(body, id.name, (d) => d.name).code,
    );
    final x = compileFunction(body, id.name, (d) => d.name).code;
    void check(List<int> ac, List<int> xc, List<int> blocks, bool ok) =>
        out.writeln(
          'example : heap_words.nullable $ac $xc $blocks $link '
          '$field ($missing) = $ok := by decide +kernel',
        );
    check(a, x, order, true);
    if (count == 0) {
      check(a, x, [...order]..removeLast(), false);
      for (final (i, bits) in [1024, 1 << 24, 1024, 1, 32, 1].indexed) {
        check([...a]..[i] ^= bits, x, order, false);
      }
      for (final i in [2, 3, 6, 7, 8, 12, 13, 17, 22]) {
        check(a, [...x]..[i] ^= 1, order, false);
      }
    }
    count++;
  }
  _rewrote(count, 'nullable field reads');
  return count;
}

/// Both AArch64 hosts use this instruction selector. Test a reverse
/// pair whose second result can overwrite its input register.
int _heapBases(StringBuffer out) {
  const id = (library: 'formal', name: 'heapBase');
  const isolated = {heapState: 0};
  var count = _nullableLoads(out);
  for (final linux in [false, true]) {
    final body = _HeapTrace(4, linux).code[allocateInitialized]!;
    final fn = arm.compileFunction(
      body,
      body.declaration.name,
      (d) => d.name,
      isolated: isolated,
    );
    final code = Uint32List.sublistView(fn.code);
    final first = code.indexOf(0xf900041f);
    final loop = code.sublist(first, first + 7);
    out.writeln('example : heap_words.clear $loop = true := by decide +kernel');
    for (final (i, change) in [1, 1024, 1, 32, 1, 65536, 32].indexed) {
      final wrong = [...loop]..[i] ^= change;
      out.writeln(
        'example : heap_words.clear $wrong = false := by decide +kernel',
      );
    }
    count++;
  }
  for (final offset in [youngCursor, youngLimit, youngFresh, youngGrant]) {
    final builder = WordBuilder(id), b = builder.block();
    final heap = b.add(DataAddress(heapState));
    b.end = Return(b.add(LoadWord(heap, .word, offset)));
    final f = builder.finish();
    verifyLir(f, {id: 0});
    final a = arm
        .compileFunction(f, id.name, (d) => d.name, isolated: isolated)
        .code;
    final x = compileFunction(
      f,
      id.name,
      (d) => d.name,
      isolated: isolated,
    ).code;
    void check(List<int> arm, List<int> amd, bool yes) => out.writeln(
      'example : heap_words.readsSlot $arm $amd $offset = $yes := by decide +kernel',
    );
    check(a, x, true);
    if (offset == youngCursor) {
      check([...a]..[0] ^= 32, x, false);
      check(a, [...x]..[2] ^= 1, false);
    }
    count++;
  }
  for (final offset in [8, 0]) {
    final builder = WordBuilder(id), b = builder.block(1);
    final base = b.parameters.single;
    final x = b.add(LoadWord(base, .word, offset));
    final y = b.add(LoadWord(base, .word, 8 - offset));
    b.end = Return(b.add(SubI64(x, y)));
    final f = builder.finish();
    verifyLir(f, {id: 1});
    final code = arm.compileFunction(f, id.name, (d) => d.name).code;
    void check(List<int> bytes, bool yes) => out.writeln(
      'example : heap_words.subtracts $bytes $offset ${8 - offset} = $yes := by decide +kernel',
    );
    check(code, true);
    check([...code]..[4] ^= 32, false);
    count++;
  }
  return count;
}

/// Use the membership query the message copier calls. Its isolate base
/// and bounds have the same layout on the two AArch64 hosts.
int _arenaTest(StringBuffer out) {
  const isolated = {heapState: 0};
  LirFunction query(int unit, bool linux, bool grant) =>
      HeapPlan(
            const [],
            everyAllocation: false,
            frames: grant ? FrameUses() : null,
          )
          .services(
            (
              map: _HeapTrace._map,
              abort: (library: 'libc', name: 'abort'),
              anonymous: linux ? 32 : 4096,
            ),
            anchor: 'anchor',
            instructionBytes: unit,
            entries: {rememberStore, inArena},
          )
          .singleWhere((f) => f.declaration == inArena);
  var count = 0;
  for (final grant in [false, true]) {
    final offset = grant ? 24 : 48;
    final x = query(1, true, grant);
    verifyLir(x, {inArena: 1});
    final amd = compileFunction(
      x,
      'contains',
      (d) => d.name,
      isolated: isolated,
    ).code;
    for (final linux in [false, true]) {
      final a = query(4, linux, grant);
      verifyLir(a, {inArena: 1});
      final data = ByteData.sublistView(
        arm
            .compileFunction(a, 'contains', (d) => d.name, isolated: isolated)
            .code,
      );
      final words = [
        for (var i = 0; i < data.lengthInBytes; i += 4)
          data.getUint32(i, .little),
      ];
      void check(List<int> w, List<int> b, bool ok) => out.writeln(
        'example : heap_words.membership $offset $w $b = $ok := by decide +kernel',
      );
      check(words, amd, true);
      if (!linux) {
        // Change the bound, each rotation and the unsigned condition.
        for (final (i, bit) in [(1, 10), (3, 10), (5, 10), (7, 15)]) {
          check([...words]..[i] ^= 1 << bit, amd, false);
        }
        for (final (i, mask) in [(7, 8), (20, 1), (33, 1), (38, 14)]) {
          check(words, [...amd]..[i] ^= mask, false);
        }
      }
      count++;
    }
  }
  return count;
}
