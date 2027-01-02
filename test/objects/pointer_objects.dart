// A pointer is an address until something takes any object. All objects of one
// pointer are that pointer then.
import 'dart:ffi';
import 'dart:isolate';

final p = Pointer<Int32>.fromAddress(64), q = Pointer<Int64>.fromAddress(64);

Object any(Object value) => value;
T same<T>(T value) => value;
T? later<T>(bool isThere, T value) => isThere ? value : null;

final class Node extends Struct {
  external Pointer<Node> next;
}

class Holder(final Pointer<Void> first, final (Pointer<Int32>, int) second) {
  Pointer<Int32>? third;
  late Pointer<Int32> fourth;
}

void identity() {
  final a = any(p), b = any(p), c = any(q);
  print([identical(p, p), identical(a, b), identical(a, p), identical(a, c)]);
  print([a == b, a == c, p == q, a.hashCode == c.hashCode, a == any(64)]);
  print([
    p.toString == p.toString,
    {a, b, c}.length,
  ]);
  final byIdentity = Map<Object, int>.identity()
    ..[a] = 1
    ..[b] = 2
    ..[c] = 3;
  print(byIdentity.values);
}

void types() {
  final a = any(p);
  print([a.runtimeType, p.runtimeType, a is Pointer<Int32>]);
  print([a is Pointer<Int64>, a is Pointer, a is Pointer<NativeType>]);
  final Pointer<NativeType> wide = p;
  print([wide.runtimeType, wide is Pointer<Int32>, wide == p]);
  print([
    a as Pointer<Int32> == p,
    switch (a) {
      Pointer<Int64>() => 64,
      Pointer<Int32>(:final address) => address + 1,
      _ => 0,
    },
  ]);
  try {
    print(a as Pointer<Int64>);
  } on TypeError {
    print('not of Int64');
  }
  final List<Pointer<NativeType>> list = <Pointer<Int32>>[p];
  for (final Pointer<NativeType> other in [nullptr, q]) {
    try {
      list.add(other);
      print(list);
    } on TypeError {
      print('no $other');
    }
  }
}

/// Every pointer type has it, whatever variable it was in.
void none() {
  Pointer<Int32> own = nullptr;
  final a = any(own);
  print([own == nullptr, a == nullptr, identical(a, nullptr)]);
  print([a is Pointer<Int32>, a is Pointer<Int64>, a is Pointer<Never>]);
  print([(a as Pointer<Node>).address, nullptr.cast<Node>().runtimeType]);
}

void places() {
  final holder = Holder(p.cast(), (p, 1))..fourth = p + 1;
  print([holder.first, holder.second, holder.third, holder.fourth]);
  holder.third = nullptr;
  print([holder.third?.address, holder.first.cast<Int32>() == p]);
  print([same(p), same<Object>(p), later(true, p)?.address, later(false, p)]);
  int of([Pointer<Int32>? given]) => given?.address ?? -1;
  final Object Function() closure = () => p;
  print([
    of(),
    of(p),
    closure() == p,
    Function.apply(of, [p]),
  ]);
  final map = {p: 1, p + 1: 2}, list = [p, nullptr, p + 1];
  print([map[p], map[p + 1], list.indexOf(nullptr), list.reversed]);
  final dynamic unknown = p;
  print([unknown.address, unknown == p]);
  try {
    throw p;
  } on Pointer catch (thrown) {
    print(thrown == p);
  }
}

/// What a value of its own type has to do with the types that others have.
String about<T, K>(T value) => switch (value) {
  Map<K, int>() => 'map of ${value.length}',
  Comparable<K>() => 'compared ${value.compareTo(value as K)}',
  Pointer<Int8>() => 'bytes at ${value.address}',
  _ => 'other',
};

typedef Wide = (Object, (Object, int));
typedef Narrow = (Pointer<Int32>, (Pointer<Int8>, int));

Narrow? narrow(Wide? record) => record as Narrow?;

void others() {
  print([
    about<Map<int, int>, int>({1: 2}),
    about<String, String>('a'),
  ]);
  print([about<Pointer<Int32>, int>(p), about<Pointer<Int8>, int>(p.cast())]);
  print(about<Pointer<Int32>, int>(nullptr));
  for (final record in <Wide?>[(p, (p.cast<Int8>(), 1)), null]) {
    print(narrow(record));
  }
}

Iterable<Pointer<Int8>> up(Pointer<Int8> from) sync* {
  for (var at = from; at.address < 4; at += 1) {
    yield at;
  }
}

Future<void> main() async {
  identity();
  types();
  none();
  places();
  others();
  print(up(nullptr).map((at) => at.address));
  Pointer<Int32> awaited = nullptr;
  await Future(() => awaited = p);
  final port = ReceivePort()
    ..sendPort.send((awaited, Holder(p.cast(), (p, 2))));
  final (Pointer<Int32> one, Holder two) =
      await port.first as (Pointer<Int32>, Holder);
  print([one == p, two.first, two.second]);
}
