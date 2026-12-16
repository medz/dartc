part of 'formal.dart';

/// The same non-tail call leaves all arguments live. Three independent
/// returns exercise both branches to the common restoration sequence.
LirFunction _returnArms(int count, int size, int gap) {
  const id = (library: 'formal', name: 'across');
  final f = WordBuilder(id);
  final entry = f.block(count),
      a = f.block(),
      b = f.block(),
      c = f.block(),
      d = f.block();
  final p = size == 0 ? entry.number(0) : entry.add(StackSpace(size));
  final x = entry.add(
    CallDirect((library: 'formal', name: 'touch'), [p], collects: true),
  );
  entry.end = Branch(x, a.edge(), b.edge());
  a.end = Return(a.offset(entry.parameters.first, 41));
  var next = entry.parameters.last;
  for (var i = 0; i < gap; i++) {
    next = b.offset(next, i + 1);
  }
  b.end = Branch(next, c.edge(), d.edge());
  var sum = entry.parameters.first;
  for (final add in entry.parameters.skip(1)) {
    sum = c.add(AddI64(sum, add));
  }
  c.end = Return(c.offset(sum, 3));
  d.end = Return(d.offset(entry.parameters.last, 43));
  return f.finish();
}

int _returnFrames(StringBuffer out) {
  var checked = 0;
  for (final (n, size, gap) in [
    (1, 0, 0),
    (1, 16, 0),
    (2, 0, 0),
    (3, 0, 0),
    (3, 8, 0),
    (3, 104, 0),
    (4, 128, 0),
    (1, 512, 0),
    (2, 4064, 0),
    (3, 4080, 0),
    (4, 4096, 35),
    (4, 8209, 0),
  ]) {
    final body = _returnArms(n, size, gap);
    final symbol = body.declaration.name;
    verifyLir(body, {const (library: 'formal', name: 'touch'): 1});
    for (final a64 in [false, if (size >= 512) true]) {
      final fragment = (a64 ? arm.compileFunction : compileFunction)(
        body,
        symbol,
        (d) => d.name,
      );
      final site = fragment.safepoints.single;
      final saved = [
        for (var i = 0; i < site.saved.length; i++) site.saved[i]!,
      ];
      final bytes = fragment.code;
      final code = a64
          ? Uint32List.sublistView(bytes).toList()
          : bytes.toList();
      final (start, first, second) = _returnSites(
        code,
        bytes,
        a64,
        site.offset,
        n,
        size,
      );
      void emit(List<int> image, List<int> locations, bool ok) => out.writeln(
        'example : native_returns.accepts $a64 $n $size $start $first $second '
        '$locations $image = $ok := by decide +kernel',
      );
      emit(code, saved, true);
      if (!a64 && n == 3 && size <= 8) {
        // PUSH after RBX, R12 and R13. POP into RAX would lose the result.
        emit([...code]..[9] ^= 1, saved, false);
        emit([...code]..setRange(start, start + 2, [0x58, 0x90]), saved, false);
        emit(code, [...saved, 32], false);
      }
      if (gap != 0) {
        final bad = [...code];
        bad[start + (a64 ? 0 : 5)] ^= 1;
        emit(bad, saved, false);
        final jump = [...code];
        jump[first + (a64 ? 0 : 1)] ^= 1;
        emit(jump, saved, false);
        emit(code, [saved.first + 8, ...saved.skip(1)], false);
      }
      checked++;
    }
  }
  return checked;
}

/// Locate the one return without following either branch or inspecting
/// the reported frame map. Lean checks the instructions at all three sites.
(int, int, int) _returnSites(
  List<int> code,
  Uint8List bytes,
  bool a64,
  int after,
  int n,
  int size,
) {
  final sites = <int>[];
  final jumps = <int>[];
  for (var pc = after ~/ (a64 ? 4 : 1); pc < code.length;) {
    sites.add(pc);
    final op = code[pc];
    if (a64 ? op >> 26 == 5 : op == 0xeb || op == 0xe9) jumps.add(pc);
    pc += a64 ? 1 : _grantInstruction(bytes, pc);
  }
  final ret = sites.singleWhere((i) => code[i] == (a64 ? 0xd65f03c0 : 0xc3));
  final length = a64
      ? 2 + (n + 1) ~/ 2
      : n == 1
      ? 2
      : n + 1 + (size == 0 && n.isEven ? 0 : 1);
  final [first, second] = jumps;
  return (sites[sites.indexOf(ret) - length], first, second);
}
