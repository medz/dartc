import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'dartc:memory';

/// Writes [count] numbers, for which it makes more pages usable as it goes.
@heapless
int fill(Pages pages, int count) {
  const step = 1 << 20;
  final numbers = pages.start.cast<Int64>();
  var ready = 0;
  for (var i = 0; i < count; i++) {
    if (i * 8 == ready) {
      pages.protect(ready, ready + step, .readWrite);
      ready += step;
    }
    numbers[i] = i;
  }
  return ready;
}

@heapless
int sum(Pointer<Int64> numbers, int count) {
  var sum = 0;
  for (var i = 0; i < count; i++) {
    sum += numbers[i];
  }
  return sum;
}

/// A list that grows in place, and gives its memory back.
void grow() {
  const count = 8000000;
  final pages = Pages.open(1 << 38, .none);
  print((pages.length, pages.start.address % Pages.size));
  final used = fill(pages, count);
  print((used, sum(pages.start.cast(), count)));
  final full = ProcessInfo.currentRss;
  pages.discard(0, pages.length);
  print('gave back ${full - ProcessInfo.currentRss > 50 << 20}');
  print((fill(pages, 10), sum(pages.start.cast(), 1000)));
  pages.close();
}

/// What is in a page while the access to it changes.
void keep() {
  final size = Pages.size;
  final pages = Pages.open(4 * size), at = pages.start;
  for (var i = 0; i < 4; i++) {
    at[i * size] = i + 1;
  }
  List<int> held() => [for (var i = 0; i < 4; i++) at[i * size]];
  pages.protect(size, 3 * size, .none);
  pages.protect(0, 4 * size, .read);
  print(held());
  pages.protect(0, 4 * size, .readWrite);
  at[3 * size] += 10;
  pages.discard(size, 2 * size, .readWrite);
  print(held());
  at[size] = 5;
  pages.discard(size, 2 * size, .read);
  print(held());
  // None of these has memory, or only some.
  pages.discard(0, 2 * size);
  pages.protect(size, 4 * size, .none);
  pages.protect(0, 4 * size, .none);
  pages.protect(0, 4 * size, .readWrite);
  print(held());
  pages.close();
}

void refuse() {
  final size = Pages.size;
  final pages = Pages.open(2 * size);
  for (final (from, to) in [
    (0, 1),
    (1, size),
    (-size, size),
    (size, 0),
    (0, 3 * size),
  ]) {
    print((pages.tryProtect(from, to, .none), pages.tryDiscard(from, to)));
    for (final act in [
      () => pages.protect(from, to, .none),
      () => pages.discard(from, to),
    ]) {
      try {
        act();
      } on ArgumentError catch (error) {
        print(error.message);
      }
    }
  }
  pages
    ..protect(size, size, .none)
    ..discard(0, 0)
    ..start[size] = 1;
  print((pages.tryProtect(0, 0, .none), pages.tryDiscard(0, 0)));
  pages.close();

  for (final length in [0, 1, -size, 1 << 60]) {
    final none = Pages.tryOpen(length);
    print((none.start == nullptr, none.length));
    none.close();
    try {
      Pages.open(length);
    } on ArgumentError catch (error) {
      print(error.message);
    }
  }
}

Future<void> main() async {
  grow();
  keep();
  refuse();
  // Each is at another place, and any thread can use it.
  final pages = Pages.open(Pages.size);
  final address = pages.start.address;
  await Isolate.run(() => Pointer<Int64>.fromAddress(address).value = 7);
  print(pages.start.cast<Int64>().value);
  pages.close();
}
