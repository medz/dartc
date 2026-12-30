// An immediate kill ends isolates that ask an iterator without an end for more in
// the loops of the libraries.

import 'dart:async';
import 'dart:isolate';

final searches = <String, Object? Function()>{
  'where': () => Endless().where((v) => v == 2).isEmpty,
  'whereType': () => Endless().whereType<String>().isEmpty,
  'expand': () => Endless().expand((v) => const <int>[]).isEmpty,
  'skipWhile': () => Endless().skipWhile((v) => v == 1).isEmpty,
  'skip': () => Endless().skip(1 << 60).isEmpty,
  'takeWhile': () => Endless().takeWhile((v) => v == 1).length,
  'length': () => Endless().length,
  'last': () => Endless().last,
  'contains': () => Endless().contains(3),
  'fold': () => Endless().fold<int>(0, (a, b) => a ^ b),
  'reduce': () => Endless().reduce((a, b) => a ^ b),
  'any': () => Endless().any((v) => v == 2),
  'every': () => Endless().every((v) => v == 1),
  'firstWhere': () => Endless().firstWhere((v) => v == 2),
  'elementAt': () => Endless().elementAt(1 << 60),
  'map': () => Endless().map((v) => v + 1).contains(1),
  'cast': () => Endless().cast<num>().contains(5),
  'followedBy': () => Endless().followedBy([1]).contains(5),
  'set': () => {...Endless()},
  'toSet': () => Endless().toSet(),
  'containsAll': () => {1}.containsAll(Endless()),
  'addAllSet': () => <int>{}..addAll(Endless()),
  'generate': () => Iterable.generate(1 << 60, (i) => 1).contains(2),
  'mapFrom': () => Map.fromIterable(Endless()),
  'indexed': () => Endless().indexed.any((v) => v.$2 == 2),
  'nonNulls': () => Endless().map<int?>((_) => null).nonNulls.isEmpty,
  'removeAll': () => <int>{}..removeAll(Endless()),
  'lastWhere': () => Endless().lastWhere((v) => v == 2, orElse: () => 1),
  'single': () => Endless().singleWhere((v) => v == 2),
  'lazy': () => Iterable.generate(1 << 60).where((v) => v < 0).isEmpty,
  'fromEntries': () => Map.fromEntries(Endless().map((v) => MapEntry(v, v))),
  'deeper': () => deeper().isEmpty,
  'naturals': () => naturals().where((v) => v < 0).isEmpty,
};

class Endless extends Iterable<int> implements Iterator<int> {
  @override
  Iterator<int> get iterator => this;

  @override
  int get current => 1;

  @override
  bool moveNext() => true;
}

Iterable<int> deeper() sync* {
  yield* deeper();
}

Iterable<int> naturals() sync* {
  yield* Endless();
}

void search((SendPort, String) start) {
  start.$1.send(null);
  searches[start.$2]!();
}

Future<void> main() async {
  for (final name in searches.keys) {
    final port = ReceivePort(), exit = ReceivePort();
    final isolate = await Isolate.spawn(search, (
      port.sendPort,
      name,
    ), onExit: exit.sendPort);
    await port.first;
    isolate.kill(priority: Isolate.immediate);
    await exit.first.timeout(
      const Duration(seconds: 5),
      onTimeout: () => throw StateError('$name goes on'),
    );
  }
  print('all is well');
}
