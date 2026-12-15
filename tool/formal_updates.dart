part of 'formal.dart';

// Number inputs by ABI position before register allocation. Include aliases
// and arguments in both banks of the System V register encoding.
int _updates(StringBuffer out) {
  _updateGuards();
  const id = (library: 'formal', name: 'change');
  var count = 0;
  for (final (i, j, k) in [
    (0, 1, 2),
    (1, 0, 5),
    (4, 5, 3),
    (5, 5, 5),
    (3, 1, 1),
    (2, 3, 0),
    (0, 0, 0),
  ]) {
    for (final put in [true, false]) {
      for (final words in [null, false, true]) {
        final f = WordBuilder(id), b = f.block(6), p = b.parameters;
        final address = switch (words) {
          null => p[i],
          false => b.add(AddI64(p[i], p[j])),
          true => b.add(SubProductI64(p[i], p[j], b.number(-8))),
        };
        final old = b.add(LoadWord(address, .word));
        final result = b.add(put ? OrI64(old, p[k]) : AndI64(old, p[k]));
        b.add(StoreWord(address, result, .word));
        b.end = Return(p[0]);
        final body = f.finish();
        verifyLir(body, {id: 6});
        final a = Uint32List.sublistView(
          arm.compileFunction(body, id.name, (d) => d.name).code,
        );
        final x = compileFunction(body, id.name, (d) => d.name).code;
        final off = words == null ? 'none' : 'some ($j,$words)';
        void check(List<int> arm, List<int> amd, bool ok) => out.writeln(
          'example : updates.check $arm $amd ⟨$i,$off,$k,$put⟩ = $ok := by decide +kernel',
        );
        check(a, x, true);
        if (put && i == 4 && words == true) {
          for (final (n, bit) in [
            (0, 5),
            (0, 12),
            (0, 16),
            (1, 0),
            (1, 16),
            (1, 29),
            (2, 5),
            (2, 22),
          ]) {
            check([...a]..[n] ^= 1 << bit, x, false);
          }
          for (final (n, bit) in [
            (2, 3),
            (3, 0),
            (3, 1),
            (3, 2),
            (3, 3),
            (4, 3),
            (5, 3),
            (6, 0),
            (6, 3),
            (6, 6),
          ]) {
            check(a, [...x]..[n] ^= 1 << bit, false);
          }
        }
        count++;
      }
    }
  }
  return count + _bitMasks(out);
}

int _bitMasks(StringBuffer out) {
  const id = (library: 'formal', name: 'mask');
  var count = 0;
  for (var i = 0; i < 6; i++) {
    for (final high in [null, false, true]) {
      final f = WordBuilder(id), b = f.block(6), p = b.parameters;
      final j = (i + 1) % 6;
      if (high == null) {
        final flipped = b.add(XorI64(p[i], b.number(-1)));
        b.end = Return(b.add(AndI64(flipped, p[j])));
      } else {
        final lit = b.number(high ? -1 : 1);
        final bits = i.isEven ? b.add(CopyI64(lit)) : lit;
        b.end = Return(b.add(ShiftLeftI64(bits, p[i])));
      }
      final body = f.finish();
      verifyLir(body, {id: 6});
      if (high == null) {
        final a = Uint32List.sublistView(
          arm.compileFunction(body, id.name, (d) => d.name).code,
        );
        out.writeln(
          'example : updates.bic $a = some ($i,$j) := by decide +kernel',
        );
        if (i == 4) {
          for (final bit in [0, 5, 16, 21]) {
            final bad = [...a]..[0] ^= 1 << bit;
            out.writeln(
              'example : updates.bic $bad ≠ some ($i,$j) := by decide +kernel',
            );
          }
        }
      } else {
        final x = compileFunction(body, id.name, (d) => d.name).code;
        out.writeln(
          'example : updates.bit $x = some ($i,$high) := by decide +kernel',
        );
        final a = Uint32List.sublistView(
          arm.compileFunction(body, id.name, (d) => d.name).code,
        );
        out.writeln(
          'example : updates.armBit $a = some ($i,$high) := by decide +kernel',
        );
        if (i == 0 && !high) {
          // MOV and LSLV agree on the same register, but MOV has
          // overwritten the incoming shift distance.
          final alias = [a[0] & ~31, a[1] & ~(31 << 5), a[2]];
          out.writeln(
            'example : updates.armBit $alias = none := by decide +kernel',
          );
          final redundant = [0xb8, 1, 0, 0, 0, ...x];
          out.writeln(
            'example : updates.bit $redundant = none := by decide +kernel',
          );
        }
        if (i == 5 && high) {
          for (final n in [1, 3, 5, 6, 8]) {
            final bad = [...x]..[n] ^= 8;
            out.writeln(
              'example : updates.bit $bad ≠ some ($i,$high) := by decide +kernel',
            );
          }
        }
      }
      count++;
    }
  }
  return count;
}

void _updateGuards() {
  const id = (library: 'formal', name: 'retain');
  for (final change in [
    'none',
    'byte',
    'narrow',
    'offset',
    'address',
    'source',
    'xor',
    'old',
    'result',
    'base',
    'spill',
  ]) {
    final f = WordBuilder(id), b = f.block(3);
    final [base, index, mask] = b.parameters;
    final addr = b.add(AddI64(base, index));
    final old = b.add(LoadWord(addr, change == 'byte' ? .byte : .word));
    final result = b.add(
      change == 'xor' ? XorI64(old, mask) : AndI64(old, mask),
    );
    b.add(
      StoreWord(
        change == 'address' ? base : addr,
        change == 'source' ? mask : result,
        change == 'narrow' ? .byte : .word,
        change == 'offset' ? 8 : 0,
      ),
    );
    b.end = Return(switch (change) {
      'old' => old,
      'result' => result,
      'base' => addr,
      _ => base,
    });
    final body = f.finish();
    verifyLir(body, {id: 3});
    final file = RegisterFile(
      words: [
        0,
        1,
        if (change != 'spill') ...[2, 3, 4, 5],
      ],
      doubles: const [],
      preserved: const [],
      preservedDoubles: const [],
      arguments: (args, _) => [for (final (i, p) in args.indexed) (p, i)],
      result: (_) => 0,
    );
    final a = RegisterAllocation(body, file);
    final ops = body.blocks.single.definitions;
    final ordinary = a.wordUpdate(ops, 1);
    final indexed = a.indexedUpdate(ops, 0);
    final keep = change == 'base' || change == 'spill' || change == 'none';
    if ((ordinary != null) != keep || (indexed != null) != (change == 'none')) {
      throw StateError('Invalid word update with $change');
    }
  }
}

// Leaf arguments, including the high x64 bank. Neither encoder
// supplies the source index or the reference population.
int _populationInstructions(StringBuffer out) {
  _spilledCount(out);
  const id = (library: 'formal', name: 'population');
  var count = 0;
  for (var i = 0; i < 6; i++) {
    final f = WordBuilder(id), b = f.block(6);
    b.end = Return(b.add(PopulationI64(b.parameters[i])));
    final body = f.finish();
    verifyLir(body, {id: 6});
    final a = Uint32List.sublistView(
      arm.compileFunction(body, id.name, (d) => d.name).code,
    );
    final x = compileFunction(body, id.name, (d) => d.name).code;
    for (final (name, code, edits) in [
      ('arm', a, [0, 1, 2, 3]),
      ('amd', x, [2, 9, 12, 25, 35, 38, 49, 62, 68, 81, 87]),
    ]) {
      void check(List<int> image, bool ok) {
        final relation = ok ? '=' : '≠';
        out.writeln(
          'example : population.$name $image $relation some $i := by decide +kernel',
        );
      }

      check(code, true);
      if (i == 5) {
        for (final index in edits) {
          check([...code]..[index] ^= 1, false);
        }
      }
    }
    count++;
  }
  return count;
}

// Keep all allocatable words live across the count. The spilled
// result borrows the return register, which must survive unchanged.
void _spilledCount(StringBuffer out) {
  const id = (library: 'formal', name: 'pressure');
  final f = WordBuilder(id), b = f.block(6), p = b.parameters;
  final live = [
    for (var i = 0; i < 24; i++) b.add(AddI64(p[i % 6], b.number(i))),
  ];
  final bits = b.add(PopulationI64(p.last));
  var sum = p.last;
  for (final v in live) {
    sum = b.add(AddI64(sum, v));
  }
  b.end = Return(b.add(AddI64(sum, bits)));
  final body = f.finish();
  verifyLir(body, {id: 6});
  final x = compileFunction(body, id.name, (d) => d.name).code;
  final start = x.indexOf(0x66);
  final end = x.indexOf(0x66, start + 1);
  if (start < 0 || end <= start) throw StateError("No spilled count");
  final bytes = x.sublist(start, end + 5);
  void check(List<int> code, bool ok) => out.writeln(
    'example : population.spill $code = $ok := by decide +kernel',
  );
  check(bytes, true);
  for (final i in [4, 7, bytes.length - 1]) {
    check([...bytes]..[i] ^= 1, false);
  }
}
