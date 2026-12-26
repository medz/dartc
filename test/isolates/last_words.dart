// The large arrays of the last message of an isolate get to the other one, and
// the isolate keeps them if it cannot send the message.

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

void check(bool holds, String what) {
  if (holds) return;
  stderr.writeln('Wrong: $what');
  exitCode = 1;
}

Uint8List numbers(int length, int seed) {
  final result = Uint8List(length);
  for (var i = 0; i < length; i++) {
    result[i] = i * seed >> 5;
  }
  return result;
}

bool same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

const int block = 1 << 18;

Future<void> main() async {
  await sizes();
  await shapes();
  await many();
  await rounds();
  await together();
  await failures();
  await nobody();
  if (exitCode == 0) print('done');
}

/// Around the least size that moves, and with ends inside a page.
Future<void> sizes() async {
  for (final size in [
    for (var i = -40; i <= 40; i += 5) block + i,
    for (var i = -3; i <= 3; i++) 3 * block + 4096 + i,
    20 * block + 77,
  ]) {
    final got = await Isolate.run(() => numbers(size, 7));
    check(same(got, numbers(size, 7)), 'size $size');
  }
}

/// Views share their bytes, and a view can start inside them.
Future<void> shapes() async {
  final (all, part, wide, others, small) = await Isolate.run(() {
    final all = numbers(3 * block + 8, 3);
    final part = Uint8List.sublistView(all, 4099, 2 * block);
    final wide = Float64List.sublistView(all, 8);
    return (
      all,
      part,
      wide,
      [for (var i = 1; i < 5; i++) numbers(i * block, i)],
      {'text': 'x' * 10, 'list': numbers(30, 9)},
    );
  });
  final expected = numbers(3 * block + 8, 3);
  check(same(all, expected), 'the whole');
  check(same(part, expected.sublist(4099, 2 * block)), 'a part');
  part[1] = 201;
  check(all[4100] == 201, 'a part shares its bytes');
  wide[0] = 2.5;
  check(all.buffer.asByteData().getFloat64(8, Endian.host) == 2.5, 'wide');
  for (final (i, other) in others.indexed) {
    check(same(other, numbers((i + 1) * block, i + 1)), 'list $i');
  }
  check(small['text'] == 'x' * 10, 'the text');
  check(same(small['list']! as List<int>, numbers(30, 9)), 'the small list');

  // They can go on as others do.
  final back = await Isolate.run(() => part);
  check(same(back, part), 'back');
}

/// Many arrays, more than the first tables of the message have room for.
Future<void> many() async {
  final got = await Isolate.run(() {
    final all = [for (var i = 0; i < 90; i++) numbers(block + i, i + 1)];
    return [
      for (final one in all) (one, Uint8List.sublistView(one, 5), [one.length]),
    ];
  });
  for (final (i, (all, part, [length])) in got.indexed) {
    check(length == block + i && same(all, numbers(block + i, i + 1)), '$i');
    part[0] = 99;
    check(all[5] == 99, 'part $i');
  }
}

/// The arrays live and die as others, among many.
Future<void> rounds() async {
  final kept = <Uint8List>[];
  for (var round = 0; round < 60; round++) {
    final got = await Isolate.run(() {
      final waste = [for (var i = 0; i < 2000; i++) List.filled(i % 50, i)];
      return (numbers(block + round * 999, round + 1), waste.length);
    });
    if (round % 6 == 0) kept.add(got.$1);
  }
  for (final (i, one) in kept.indexed) {
    final round = 6 * i;
    check(same(one, numbers(block + round * 999, round + 1)), 'round $round');
  }
}

/// An array can lie where others came in before, each in pages of its own.
Future<void> together() async {
  final (all, sum) = await Isolate.run(() async {
    var sum = 0;
    for (var i = 0; i < 40; i++) {
      final part = await Isolate.run(() => numbers(block + 5000 * i, i));
      sum += part.last;
    }
    // The parts are dead, so the next arrays can take their place.
    final waste = [for (var i = 0; i < 200000; i++) List.filled(20, i)];
    return (numbers(16 * block, 11), sum + waste.length);
  });
  check(same(all, numbers(16 * block, 11)), 'all together');
  check(sum > 200000, 'the sum');
}

/// The isolate goes on with its bytes if something else cannot be sent.
Future<void> failures() async {
  final good = await Isolate.run(() {
    final bytes = numbers(4 * block, 5), port = RawReceivePort();
    try {
      Isolate.exit(ReceivePort().sendPort, [bytes, port]);
    } on ArgumentError {
      port.close();
      return (same(bytes, numbers(4 * block, 5)), bytes);
    }
  });
  check(good.$1, 'the bytes stay after a failure');
  check(same(good.$2, numbers(4 * block, 5)), 'and can be sent then');
}

/// What nobody takes is freed.
Future<void> nobody() async {
  final port = ReceivePort(), to = port.sendPort;
  port.close();
  final before = ProcessInfo.currentRss;
  for (var i = 0; i < 40; i++) {
    final end = ReceivePort();
    await Isolate.spawn(
      (_) {
        Isolate.exit(to, numbers(16 * block, 1));
      },
      null,
      onExit: end.sendPort,
    );
    await end.first;
  }
  final more = ProcessInfo.currentRss - before;
  check(more < 80 << 20, 'undelivered bytes stay: $more');
}
