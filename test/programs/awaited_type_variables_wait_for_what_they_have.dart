import 'dart:async';

class Thing {}

/// A thing that is a future of anything, too.
class Both<T>(final Future<T> _future) extends Thing implements Future<T> {
  @override
  Object? noSuchMethod(Invocation call) => throw UnimplementedError();

  @override
  Future<R> then<R>(
    FutureOr<R> Function(T value) onValue, {
    Function? onError,
  }) => _future.then(onValue, onError: onError);
}

Future<bool> waits<X extends Object>(X value) async =>
    !identical(value, await value);

Future<bool> waitsForThing<X extends Thing>(X value) async =>
    !identical(value, await value);

Future<bool> waitsForEither<X extends FutureOr<Thing>>(X value) async {
  final Thing thing = await value;
  return !identical(value, thing);
}

/// A future of itself.
class Loop implements Future<Loop> {
  @override
  Object? noSuchMethod(Invocation call) => throw UnimplementedError();

  @override
  Future<R> then<R>(
    FutureOr<R> Function(Loop value) onValue, {
    Function? onError,
  }) => Future.sync(() => onValue(this));
}

Future<bool> waitsForLoop<X extends Object>(X value) async {
  if (value is! Loop) return false;
  final Loop loop = await value;
  return identical(value, loop);
}

Future<void> main() async {
  print(await waits<Object>(Future<Object>.value(1)));
  // A future of null is no future of an object.
  print(await waits<Object>(Future<Object?>.value()));
  print(await waitsForThing<Thing>(Both(Future.value(Thing()))));
  print(await waitsForEither<Thing>(Both(Future.value(Thing()))));
  print(await waitsForEither<Thing>(Both<Object?>(Future.value())));
  print(await waitsForLoop<Object>(Loop()));
}
