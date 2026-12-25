// Functions with async, async* and sync* that share their code for several
// types. What starts one needs the type variables of the receiver, and those
// of the functions around a local one.

import 'dart:async';

class Box<T> {
  final T value;

  Box(this.value);

  Future<T?> nothing() async => null;

  Future<List<T>> future() async => [value];

  Stream<List<T>> stream() async* {
    yield [value];
    yield* Stream.value([]);
  }

  Iterable<List<T>> iterable() sync* {
    yield [value];
    yield* [[]];
  }

  Future<Map<T, S>> both<S>(S other) async => {value: other};

  Iterable<Object> inner() {
    Iterable<List<T>> local() sync* {
      yield [value];
    }

    return local();
  }
}

Future<List<T>> localFuture<T>(T value) {
  Future<List<T>> inner() async => [value];
  return inner();
}

Stream<List<T>> localStream<T>(T value) {
  Stream<List<T>> inner() async* {
    yield [value];
  }

  return inner();
}

Iterable<List<T>> localIterable<T>(T value) {
  Iterable<List<T>> inner() sync* {
    yield [value];
  }

  return inner();
}

Future<List<T>> unnamed<T>(T value) => (() async => [value])();

String kind(Object? object) => switch (object) {
  List<int>() => 'ints',
  List<String>() => 'strings',
  List<List<int>>() => 'lists',
  Map<int, bool>() || Map<String, bool>() || Map<List<int>, bool>() => 'map',
  _ => 'other',
};

Future<void> show<T>(Box<T> box) async {
  final value = box.value;
  print(await box.nothing());
  print(box.nothing() is Future<int?>);
  print(kind(await box.future()));
  print((await box.stream().toList()).map(kind).toList());
  print(box.iterable().map(kind).toList());
  print(kind(await box.both(true)));
  print(box.inner().map(kind).toList());
  print(kind(await localFuture<T>(value)));
  print((await localStream<T>(value).toList()).map(kind).toList());
  print(localIterable<T>(value).map(kind).toList());
  print(kind(await unnamed<T>(value)));
}

Future<void> main() async {
  await show(Box(1));
  await show(Box('a'));
  await show(Box([1]));
  for (final Box<Object?> box in [
    Box<int>(1),
    Box<String>('a'),
    Box<List<int>>([1]),
  ]) {
    print(kind(await box.future()));
    print((await box.stream().toList()).map(kind).toList());
    print(box.iterable().map(kind).toList());
  }
}
