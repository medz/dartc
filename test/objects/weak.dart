import 'dart:async';

/// What the collector clears, and what it has to keep.
final class Item(final int id);

final ended = <String>[];
final finalizer = Finalizer<String>(ended.add);
final names = Expando<Object>('names');

WeakReference<Item> attach(Item kept) {
  finalizer
    ..attach(Item(1), 'first')
    ..attach(Item(2), 'detached', detach: kept)
    ..attach(kept, 'kept')
    ..detach(kept);
  names[kept] = Item(4);
  names[Item(5)] = 6;
  return WeakReference(Item(7));
}

/// Gives the numbers of two lists that nothing needs after its end.
Stream<int> numbers(List<WeakReference<Object>> lists) async* {
  final own = [8], last = [9];
  lists.addAll([own, last].map(WeakReference.new));
  yield own.single;
  yield* Stream.fromIterable(last);
  print(own.length);
}

int fill() {
  var sum = 0;
  for (var i = 0; i < 300; i++) {
    sum += List.filled(10000, i)[i];
  }
  return sum;
}

Future<void> main() async {
  final kept = Item(3);
  final lost = attach(kept), held = WeakReference(kept);
  print(fill());
  print(lost.target?.id);
  print(held.target?.id);
  final watch = Stopwatch()..start();
  await Future<void>.delayed(const Duration(milliseconds: 5));
  print(watch.elapsedMicroseconds >= 5000);
  print(ended);
  print((names[kept] as Item?)?.id);
  names[kept] = null;
  print('${names[kept]} $names ${kept.id}');
  for (final value in [1, 'text', (1, 2)]) {
    try {
      names[value] = 1;
    } on ArgumentError {
      print('refused');
    }
  }
  final lists = <WeakReference<Object>>[];
  await for (final number in numbers(lists)) {
    print(number);
  }
  // The end of the stream leads here at once, and its body is no more.
  print(fill());
  print([for (final list in lists) list.target]);
}
