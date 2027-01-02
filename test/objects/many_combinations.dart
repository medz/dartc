import 'dart:async';
import 'dart:ffi';

/// The nested functions below are called for six types each. That makes more
/// than a thousand combinations, so they share their code.
void main() {
  final kinds = _Kinds(), functions = <Function>{}, casts = <Type>{};
  for (var i = 0; i < 6; i++) {
    _pick(i, <A>(A a) {
      _pick(i + 1, <B>(B b) {
        _pick(i + 2, <C>(C c) {
          _pick(i + 3, <D>(D d) {
            Map<K, V> pair<K, V>(K key, V value) => {key: value};
            T? later<T>(bool isThere, T value) => isThere ? value : null;
            final all = [a, b, c, d];
            final own = <A>[a, a], held = _Held<B>(b), record = (a, b);
            print('$A $B $C $D $all $own $held $record');
            print([own.runtimeType, held.runtimeType, pair(c, d) is Map<D, C>]);
            print([a is B, b is int, c is num, own is List<int>, null is D]);
            print([record == (a, b), later(true, d), later(false, d)]);
            print([own.map((x) => (x, c)).last, _give<A>(own).first]);
            functions
              ..add(kinds.name<A, B, C, D>)
              ..add(kinds.name<A, B, C, D>)
              ..add(kinds.name<A, B, C, A>);
            casts
              ..add(_cast<_Small, A, B, C, D>(.fromAddress(8)))
              ..add(_cast<_Large, A, B, C, D>(.fromAddress(8)));
            print(_count<List<int>, A, B, C, D>([1, 2]));
            print(_count<Set<int>, A, B, C, D>({3}));
            own[0] = a;
            held.value = b;
            print([
              own.first == a,
              held.value == b,
              {a, a}.length,
            ]);
          });
        });
      });
    });
  }
  print(functions.length);
  print(casts);
  print(functions.contains(kinds.name<int, double, bool, String>));
  print(functions.contains(kinds.name<num, double, bool, String>));
  print(functions.contains(_Kinds().name<int, double, bool, String>));
  // Each call has another type, without end.
  _nest<int>(40, 1);
  _double<int>(12, 1);
  _wrap<Function>(40);
  unawaited(_wait());
}

void _pick(int i, void Function<T>(T value) use) => switch (i % 6) {
  0 => use<int>(7),
  1 => use<double>(1.5),
  2 => use<bool>(true),
  3 => use<String>('text'),
  4 => use<int?>(null),
  _ => use<Null>(null),
};

class _Kinds() {
  String name<A, B, C, D>() => '$A $B $C $D';
}

final class _Small extends Struct {
  @Int8()
  external int value;
}

final class _Large extends Struct {
  @Int64()
  external int value;
}

Type _cast<T extends Struct, A, B, C, D>(Pointer<Never> from) =>
    from.cast<T>().runtimeType;

int _count<T extends Iterable<int>, A, B, C, D>(T values) {
  var count = 0;
  for (final v in <T>[values, values]) {
    count += v.length;
  }
  return count;
}

Iterable<T> _give<T>(List<T> values) sync* {
  yield values.last;
  yield* values;
}

class _Held<T>(var T value) {
  @override
  String toString() => '$T: $value';
}

void _nest<T>(int depth, T value) {
  if (depth > 0) return _nest<(T, int)>(depth - 1, (value, depth));
  final list = <T>[value];
  print([list.length, '$T'.length, '${list.single}'.length, list is List<int>]);
}

void _double<T>(int depth, T value) {
  if (depth > 0) return _double<(T, T)>(depth - 1, (value, value));
  print([value == value, '$value'.length, '$T'.length]);
}

void _wrap<T extends Function>(int depth) =>
    depth > 0 ? _wrap<T Function()>(depth - 1) : print('$T'.length > 200);

/// The same for functions that stop and go on.
Future<void> _wait() async {
  for (var i = 0; i < 6; i++) {
    final done = <Future<void>>[];
    _pick(i, <A>(A a) {
      _pick(i + 1, <B>(B b) {
        _pick(i + 2, <C>(C c) {
          _pick(i + 5, <D>(D d) {
            Future<T> after<T>(T value) async => await Future.value(value);
            Stream<T> events<T>(T one, T other) async* {
              yield one;
              yield other;
            }

            Future<T?> last<T>(Stream<T> events, bool Function(T) ends) async {
              T? last;
              await for (final e in events) {
                last = e;
                if (ends(e)) break;
              }
              return last;
            }

            done.add(() async {
              final a2 = await after(a), b2 = await after<B>(b);
              final both = await events(c, c).toList();
              final Future<D> future = after(d);
              print([a2, b2, both, both.runtimeType, await future]);
              print(future.runtimeType);
              print(await last<A>(events(a, a), (e) => e == a));
              print(await last<B>(events(b, b), (e) => false));
            }());
          });
        });
      });
    });
    await Future.wait(done);
  }
}
