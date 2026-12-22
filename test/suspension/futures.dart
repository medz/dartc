// [Await](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L16875-L16899) goes on with the variables and handlers that the
// body had, and [try](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L19198-L19375) sees what the future failed with.
import 'dart:async';

Future<int> one() async {
  print('one');
  return 1;
}

Future<double> half(int x) async {
  final v = await one();
  await null;
  return v / x;
}

Future<void> fails(String m) async {
  await null;
  throw StateError(m);
}

Future<void> now(String m) async {
  throw StateError(m);
}

FutureOr<int> maybe(bool b) => b ? 3 : one();
Future<String> many(int n) async {
  var s = '';
  var t = 0;
  for (var i = 0; i < n; i++) {
    try {
      if (i == 2) await fails('two');
      if (i == 3) await now('three');
      t += await maybe(i.isOdd);
      s += '$i,';
      if (i == 4) return '$s $t';
    } on StateError catch (e) {
      s += '(${e.message})';
      await null;
    } finally {
      s += await one() == 1 ? '.' : '!';
    }
  }
  return s;
}

class Box<T> {
  final T v;
  Box(this.v);
  Future<T> get later async => v;
  Future<Box<T>> self() async {
    await 0;
    return this;
  }
}

Future<int> chain(int n) async => n == 0 ? 0 : 1 + await chain(n - 1);
Future<int> forward() async => one();
FutureOr<Object> either() async => 5;
Future<Object?> dyn(dynamic d) async => await d;
Future<(int, String)> rec() async {
  final (a, b) = await rec2();
  return (a + 1, '$b!');
}

Future<(int, String)> rec2() async => (1, 'r');

/// An async function gives a future also if it is declared void.
/// [Function execution](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L12831-L12841)
void unseen() async {
  await null;
  print('unseen');
}

Future<void> waits(Object? Function() f) async {
  final given = f();
  print(given is Future<void>);
  await given;
}

/// Awaiting a value that is no future stops the body too, so its caller goes on
/// first.
Future<int> kept(int x) async {
  final twice = x * 2;
  print('in $x');
  await x;
  print('out $twice');
  return twice;
}

/// What a completer gives [later], after its cleanup.
Future<String> cleaned(Completer<int> later, List<int> live) async {
  try {
    return 'got ${await later.future + live.first}';
  } finally {
    print('cleaned $live');
  }
}

Future<void> inOrder() async {
  final value = kept(7);
  print('caller');
  print(await value);
  for (final fails in [false, true]) {
    final later = Completer<int>();
    final text = cleaned(later, [fails ? 2 : 1]);
    print('pending');
    fails ? later.completeError(StateError('late')) : later.complete(4);
    try {
      print(await text);
    } on StateError catch (e) {
      print(e.message);
    }
  }
}

void main() async {
  await inOrder();
  print('${either() is Future<Object>} ${await either()}');
  final dynamic nothing = null;
  print(await Future.value(nothing));
  print('start');
  final h = half(4);
  print('before');
  print(await h);
  print(await many(6));
  print(await many(4));
  print(await Box('x').later);
  print((await Box(1.5).self()).v);
  print(await Box<int?>(null).later);
  print(await chain(50));
  print(await forward());
  print(await dyn(one()));
  print(await dyn('s'));
  print(await rec());
  try {
    await now('caught');
  } catch (e) {
    print(e);
  }
  final f = [one(), one()];
  for (final x in f) print(await x);
  await waits(unseen);
  print('seen');
}
