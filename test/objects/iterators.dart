// A [for-in](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L18546-L18570) loop
// gets one iterator and asks it for each element. Leaving the loop asks no
// more.

import 'dart:collection';
import 'dart:typed_data';

final class Steps(final List<int> values, final int? broken)
    extends Iterable<int> {
  final log = StringBuffer();

  @override
  Iterator<int> get iterator {
    log.write('i');
    return Step(this);
  }
}

final class Step(final Steps steps) implements Iterator<int> {
  int at = -1;

  @override
  int get current {
    steps.log.write('c');
    return steps.values[at];
  }

  @override
  bool moveNext() {
    steps.log.write('m');
    if (++at == steps.broken) throw StateError('broken');
    return at < steps.values.length;
  }
}

int sum(Iterable<int> values, int last) {
  var total = 0;
  for (final value in values) {
    if (value == 0) continue;
    total = total * 10 + value;
    if (value == last) break;
  }
  return total;
}

int known(int last) {
  final values = List.filled(4, 1);
  for (var i = 0; i < 4; i++) {
    values[i] = (i + 1) % 4;
  }
  var total = 0;
  for (final value in values) {
    if (value == 0) continue;
    total = total * 10 + value;
    if (value == last) break;
  }
  return total;
}

/// Each round of the loop has [its own variable](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L18555-L18561).
List<int> captured(Iterable<int> values) {
  final read = <int Function()>[];
  for (var value in values) {
    read.add(() => value++);
  }
  return [for (final f in read) f() + f()];
}

/// A list tells that [its length changed](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/list.dart#L107-L113)
/// but not that a value did. Sets and maps
/// [typically](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/iterable.dart#L54-L58) tell too, and
/// those of dartc do.
String changed(Iterable<int> values, void Function(int) change) {
  final seen = <int>[];
  try {
    for (final value in values) {
      seen.add(value);
      if (seen.length == 1) change(value);
    }
  } on ConcurrentModificationError {
    return '$seen changed';
  }
  return '$seen';
}

final class Own(final List<int> values) extends ListBase<int> {
  @override
  int get length => values.length;

  @override
  set length(int length) => values.length = length;

  @override
  int operator [](int index) => values[index];

  @override
  void operator []=(int index, int value) => values[index] = value;
}

/// Goes through any class of list. [change] sees the values so far.
Future<String> listed(List<int> values, void Function(List<int>) change) async {
  final seen = <int>[];
  try {
    for (final value in values) {
      if (value == 2) continue;
      seen.add(value);
      change(seen);
      if (value == 7) await null;
      if (value == 9) break;
    }
  } on ConcurrentModificationError {
    return '$seen changed';
  }
  return '$seen';
}

Future<void> main() async {
  for (final last in [9, 2]) {
    final steps = Steps([1, 2, 3, 0], null);
    print('${known(last)} ${sum([1, 2, 3, 0], last)} ${sum(steps, last)}');
    print(steps.log);
  }
  final broken = Steps([1, 2], 1);
  try {
    sum(broken, 9);
  } on StateError catch (e) {
    print('${e.message} ${broken.log}');
  }
  print(captured(Steps([3, 5], null)));

  final list = [1, 2, 3], set = {1, 2, 3}, map = {1: 1, 2: 2, 3: 3};
  print(changed(list, (_) => list[1] = 7));
  print(changed(list, list.add));
  print(changed(list, list.remove));
  print(changed(set, set.remove));
  print(changed(set, (_) => set.add(9)));
  print(changed(map.keys, (key) => map[key] = 8));
  print(changed(map.keys, (_) => map[4] = 4));
  print(changed(map.values, (_) => map.clear()));

  for (final List<int> any in [
    [7, 2, 9, 4],
    List.unmodifiable([7, 2, 9]),
    Uint8List.fromList([7, 2, 5]),
    Own([7, 2, 9, 3]),
    const [],
  ]) {
    print(await listed(any, (_) {}));
  }
  final last = [7, 2, 5];
  print(await listed(last, (seen) => seen.length == 2 ? last.add(1) : null));
  print(await listed(last, (seen) => last[3] = 6));
}
