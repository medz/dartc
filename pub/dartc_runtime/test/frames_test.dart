import 'dart:math';
import 'dart:typed_data';

import 'package:dartc_runtime/dartc_runtime.dart';
import 'package:test/test.dart';

typedef _Frame = (List<int> slots, List<int> registers, Map<int, int> saved);

/// The bytes from the description of the frame at [pc] to the end of [table],
/// found as the reader in a program finds them.
Uint8List _from(Uint8List table, int pc, int unit) {
  final words = ByteData.sublistView(table);
  int word(int i) => words.getUint32(4 * i, Endian.little);
  final slice = pc ~/ 2048, gaps = 128 ~/ unit;
  var left = pc % 2048 ~/ unit, digits = 0, at = 0;
  for (var i = word(slice + 1); i < word(slice + 2); i++) {
    final byte = table[i];
    if (byte >= 128) {
      digits = digits * 128 + byte - 128;
      continue;
    }
    at ^= (digits * 128 + byte) ~/ gaps;
    digits = 0;
    left -= byte % gaps;
    if (byte % gaps != gaps - 1 && left == 0) {
      return Uint8List.sublistView(table, word(word(0) + 1) + at);
    }
  }
  fail('no frame at $pc');
}

void main() {
  for (final unit in [1, 4]) {
    test('each frame has its description, in units of $unit', () {
      final random = Random(unit);
      List<int> some(int n, int step) => [
        for (var i = 1; i <= n; i++)
          if (random.nextInt(3) == 0) i * step,
      ];
      _Frame frame() {
        final saved = some(5, 1).reversed.toList();
        return (
          [
            ...some(random.nextInt(12), 8),
            if (random.nextInt(9) == 0) 8 * (64 + random.nextInt(1000)),
          ],
          some(random.nextInt(12), 1),
          {
            for (final (i, r) in saved.indexed)
              r: 8 * (saved.length - i + (random.nextInt(4) == 0 ? 20 : 0)),
          },
        );
      }

      final table = FrameTable(unit), frames = <int, _Frame>{};
      for (var pc = 0, i = 0; i < 3000; i++) {
        pc += unit * (1 + random.nextInt(random.nextInt(9) == 0 ? 900 : 30));
        final (slots, registers, saved) = frames[pc] = frame();
        table.add(pc, slots, registers, saved);
      }
      final bytes = table.finish();
      for (final MapEntry(key: pc, value: (slots, registers, saved))
          in frames.entries) {
        final alone = FrameTable(unit)..add(0, slots, registers, saved);
        final description = _from(alone.finish(), 0, unit);
        expect(
          _from(bytes, pc, unit).take(description.length),
          description,
          reason: 'at $pc',
        );
      }
    });
  }

  test('a description that ends another takes no room', () {
    int size(List<List<int>> frames) {
      final table = FrameTable(1);
      for (final (i, slots) in frames.indexed) {
        table.add(i + 1, slots, [], {});
      }
      return table.finish().length;
    }

    // Each frame after the first adds its key alone, of two bytes.
    expect(
      size([
        [8, 160, 640],
        [160, 640],
        [640],
        [],
      ]),
      size([
            [8, 160, 640],
          ]) +
          6,
    );
  });

  test('the offsets of what most frames share have one digit', _shareOffsets);

  test(
    'a long description takes room and time in proportion to its length',
    () {
      final slots = [for (var i = 0; i < 40000; i++) 8 * (1000 + 2 * i)];
      final table = FrameTable(1)..add(1, slots, [], {});
      table.add(2, slots.sublist(39990), [], {});
      final bytes = table.finish();
      expect(bytes.length, lessThan(5 * slots.length + 100));
    },
  );
}

void _shareOffsets() {
  int size(int pairs) {
    final table = FrameTable(1)..add(0, [8], [], {});
    for (var i = 1; i < 200; i++) {
      table.add(i, [8 * i, 160], [], {});
    }
    for (var i = 0; i < pairs; i++) {
      table
        ..add(200 + 2 * i, [16], [], {})
        ..add(201 + 2 * i, [8], [], {});
    }
    return table.finish().length;
  }

  expect(size(200) - size(100), 100 * 2 * 2);
}
