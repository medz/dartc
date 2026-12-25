// An old list gives back its storage in front of a gap that a large object
// got as a whole. The search for small gaps must not take the rest of it.
import 'dart:isolate';
import 'dart:typed_data';

const count = 256;

Future<void> main() async {
  var wrong = 0;
  // One of the lengths leaves gaps just wide enough to be handed out by their
  // bounds. Each has a heap of its own, where nothing else lies between them.
  for (var length = 912; length <= 1024; length += 8) {
    wrong += await Isolate.run(() => overwritten(length));
  }
  print(wrong);
}

/// How many objects others have written over, with gaps for [length] bytes.
int overwritten(int length) {
  final large = List<Uint8List?>.filled(count, null);
  final small = List<Uint8List?>.filled(8 * count, null);
  final lists = List.generate(count, (_) => <int>[]);
  final between = <Uint8List>[];
  final recent = List<Uint8List?>.filled(4, null);
  var dead = 0;
  // Narrow gaps come first. The lists grow into them, so that the search has
  // not passed any other when their old storage goes.
  for (var i = 0; i < count ~/ 4; i++) {
    dead += Uint8List(400).length;
    between.add(Uint8List(8));
  }
  for (var i = 0; i < count; i++) {
    lists[i].add(i);
    dead += Uint8List(length).length;
    // The next storage begins at another place in its word of marks.
    between.add(Uint8List(8 * (i % 64 + 1)));
  }
  // A collection finds the gaps. The heap ends with one of these, not with
  // room for all that follows.
  for (var i = 0; i < 1000; i++) {
    recent[i % 4] = Uint8List(5000);
  }

  for (var i = 0; i < count; i++) {
    large[i] = Uint8List(1000)..fillRange(0, 1000, i);
  }
  for (var i = 0; i < count; i++) {
    lists[i].addAll([i, i]);
  }
  for (var i = 0; i < small.length; i++) {
    small[i] = Uint8List(40);
  }

  var wrong = dead - count * (length + 100);
  for (var i = 0; i < count; i++) {
    if (large[i]!.any((v) => v != i & 255)) wrong++;
    if (lists[i].any((v) => v != i)) wrong++;
  }
  for (final bytes in [...between, ...recent, ...small]) {
    if (bytes!.any((v) => v != 0)) wrong++;
  }
  return wrong;
}
