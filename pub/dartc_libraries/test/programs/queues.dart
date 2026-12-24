import 'dart:collection';

void main() {
  for (final create in <Queue<int> Function()>[
    ListQueue.new,
    DoubleLinkedQueue.new,
    () => Queue.castFrom<num, int>(Queue()),
  ]) {
    _ends(create());
    _changes(create());
  }
  final objects = Queue.of([1]).cast<Object>()..addAll([2, 3]);
  assert(_throws<TypeError>(() => objects.addFirst('a')));
  assert(_isList(objects, [1, 2, 3]));
  _entries();
  _links();
}

void _ends(Queue<int> queue) {
  for (var i = 0; i < 40; i++) {
    queue
      ..addLast(i)
      ..addFirst(-i);
  }
  assert(queue.length == 80 && queue.first == -39 && queue.last == 39);
  assert(queue.elementAt(39) == 0 && queue.elementAt(41) == 1);
  for (var i = 39; i > 0; i--) {
    assert(queue.removeFirst() == -i && queue.removeLast() == i);
  }
  assert(_isList(queue, [0, 0]) && queue.removeLast() == 0);
  assert(queue.removeLast() == 0 && queue.isEmpty);
  assert(_throws<StateError>(queue.removeFirst));
  assert(_throws<StateError>(queue.removeLast));
  assert(_throws<StateError>(() => queue.first));
}

void _changes(Queue<int> queue) {
  queue
    ..addAll([1, 2, 3, 4, 2])
    ..addFirst(0);
  assert(queue.remove(2) && !queue.remove(9));
  assert(_isList(queue, [0, 1, 3, 4, 2]));
  queue.removeWhere((x) => x.isOdd);
  assert(_isList(queue, [0, 4, 2]));
  queue.retainWhere((x) => x > 0);
  assert(_isList(queue, [4, 2]));
  queue.addAll(queue.toList());
  assert(_isList(queue, [4, 2, 4, 2]));
  assert(
    _throws<ConcurrentModificationError>(() {
      for (final element in queue) {
        queue.add(element);
      }
    }),
  );
  queue.clear();
  assert(queue.isEmpty && queue.isEmpty);
}

void _entries() {
  final queue = DoubleLinkedQueue<String>.of(['a', 'c']);
  queue.firstEntry()!.append('b');
  queue.lastEntry()!.prepend('x');
  assert('$queue' == '{a, b, x, c}' && queue.length == 4);
  // The walk goes on after the entry that is removed.
  final seen = <String>[];
  queue.forEachEntry((entry) {
    seen.add(entry.element);
    if (entry.element == 'b') {
      entry.append('new');
      entry.remove();
    }
  });
  assert(_isList(seen, ['a', 'b', 'x', 'c']) && queue.length == 4);
  assert(queue.firstEntry()!.nextEntry()!.element == 'new');
  assert(queue.lastEntry()!.nextEntry() == null);
  final alone = DoubleLinkedQueueEntry(1)..append(2);
  assert(alone.nextEntry()!.previousEntry() == alone);
}

final class _Item(final String name) extends LinkedListEntry<_Item>;

void _links() {
  final list = LinkedList<_Item>()..addAll([_Item('a'), _Item('b')]);
  final b = list.last;
  b
    ..insertBefore(_Item('x'))
    ..insertAfter(_Item('y'));
  list.addFirst(_Item('0'));
  String names() => list.map((item) => item.name).join();
  assert(names() == '0axby' && list.length == 5 && list.contains(b));
  assert(b.previous!.name == 'x' && b.next!.name == 'y' && b.list == list);
  assert(_throws<StateError>(() => list.add(b)));
  b.unlink();
  assert(names() == '0axy' && b.list == null && b.next == null);
  assert(!list.remove(b) && _throws<StateError>(b.unlink));
  assert(list.remove(list.first) && list.remove(list.last) && names() == 'ax');
  assert(
    _throws<ConcurrentModificationError>(() {
      for (final item in list) {
        item.unlink();
      }
    }),
  );
  list.clear();
  assert(list.isEmpty && _throws<StateError>(() => list.first));
}

bool _isList(Iterable<Object?> actual, List<Object?> expected) {
  final elements = actual.toList();
  if (elements.length != expected.length) return false;
  for (var i = 0; i < elements.length; i++) {
    if (elements[i] != expected[i]) return false;
  }
  return true;
}

bool _throws<T extends Object>(void Function() action) {
  try {
    action();
  } on T {
    return true;
  }
  return false;
}
