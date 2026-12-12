part of 'formal.dart';

Future<void> _checkIsa(String lean, String bin) async {
  final out = StringBuffer('import dartc.isa.encoding\nopen encoding\n');
  final random = Random(363);
  final logical = _logical(out, random);
  final arm = _armBranches(out, random);
  final x86 = _x86Branches(out, random);
  final addresses = _addresses(out, random);
  _rewrote(logical, 'A64 logical immediates');
  _rewrote(arm, 'Arm64Assembler.finish');
  _rewrote(x86, 'X64Assembler.finish');
  _rewrote(addresses, 'X64Assembler.lea');
  final file = File('$lean/.lake/Encoding.lean')..writeAsStringSync('$out');
  await _run(['$bin/lake', 'env', '$bin/lean', file.path], lean);
  stdout.writeln(
    'Lean accepts $logical masks, $arm A64 and $x86 x86-64 branches, '
    'and $addresses effective addresses.',
  );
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

int _armBranches(StringBuffer out, Random random) {
  var count = 0;
  for (final gap in [
    0,
    1,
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
