import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

/// A program gives back what it used at a peak once it went without that for
/// some time, also if an object from then lives on at the end of the heap. What
/// it keeps stays as it was, and what it makes in returned memory starts empty.
Future<void> main() async {
  run();
  await Isolate.run(run);
}

void run() {
  final kept = <Node>[];
  for (var round = 0; round < 3; round++) {
    kept.add(peak(700000));
    final most = ProcessInfo.currentRss;
    var least = most;
    // Far less than half of the peak has to do for as long as it took and more.
    for (var i = 0; i < 600000 && least > most ~/ 3; i++) {
      quiet(i);
      if (i % 100 == 0) least = ProcessInfo.currentRss;
    }
    print('${most > 60 << 20} ${least <= most ~/ 3}');
    empty(4 << 20);
    for (final node in kept) {
      if (node.name != 'node ${node.id}' || node.tags.last != node.id + 2) {
        throw StateError('changed: ${node.id} ${node.name} ${node.tags}');
      }
    }
  }
  print(kept.map((node) => node.name).join(' '));
}

final class Node(final int id) {
  final String name = 'node $id';
  final List<int> tags = [id, id + 1, id + 2];
}

/// The last of [count] objects that live at the same time.
Node peak(int count) {
  final all = [for (var i = 0; i < count; i++) Node(i)];
  var sum = 0;
  for (final node in all) {
    sum += node.tags.first;
  }
  if (sum != count * (count - 1) ~/ 2) throw StateError('$sum');
  return all.last;
}

void quiet(int round) {
  final some = [for (var i = 0; i < 100; i++) Node(round + i)];
  if (some[round % 100].tags[1] != round + round % 100 + 1)
    throw StateError('$round');
}

void empty(int length) {
  final bytes = Uint8List(length),
      places = List<Object?>.filled(length >> 3, null);
  if (bytes.any((b) => b != 0) || places.any((p) => p != null)) {
    throw StateError('not empty');
  }
}
