// Two generic functions are compared with the same new type parameters, each
// with its bound. What stands for the type parameter of a class can be one of
// these, also inside another function.
// [Subtyping](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/resources/type-system/subtyping.md#L214-L256)
import 'dart:async';

class Source<T> {}

/// [T] is the result of a generic function here, and a part of it below.
class Made<T> implements Source<T Function<S>(S)> {}

class Paired<T> implements Source<(T, S) Function<S>(S)> {}

/// [T] is under two functions here, the inner of which takes it.
class Taken<T> implements Source<void Function<S>(void Function<R>(T, S, R))> {}

class Deep<T> implements Source<Made<T> Function<S>(R Function<R>(S))> {}

T number<T extends num>(T x) => x;
T? optional<T extends int?>(T x) => x;
T any<T>(T x) => x;
T comparable<T extends Comparable<T>>(T x) => x;
List<S> two<S, T extends List<S>>(S x, {required T list}) => list;

void made<Q>(Source<Q Function<S>(S)> x, Q y) {}
void paired<Q>(Source<(Q, S) Function<S>(S)> x, Q y) {}
void taken<Q>(Source<void Function<S>(void Function<R>(Q, S, R))> x, Q y) {}
void deep<Q>(
  Source<Source<Q Function<S>(S)> Function<S>(R Function<R>(S))> x,
) {}

/// The function that it takes has one more function around it.
void third(void Function<P>(void Function<Q>(Source<Q Function<S>(S)>, P)) x) {}

bool isA<T>(Object? object) => object is T;

void main() {
  final all = <Object>[number, optional, any, comparable, two];
  final more = <Object>[made, paired, taken, deep, third];
  void show(String name, List<bool> answers) =>
      print('$name: ${answers.map((b) => b ? 'yes' : 'no').join(' ')}');

  final Object f = all[0];
  show('a parameter has its bound', [
    isA<num Function<X extends num>(X)>(f),
    isA<num? Function<X extends num>(X)>(f),
    isA<Object Function<X extends num>(X)>(f),
    isA<Comparable<num> Function<X extends num>(X)>(f),
    isA<FutureOr<num> Function<X extends num>(X)>(f),
    isA<FutureOr<X> Function<X extends num>(X)>(f),
    f is num Function<X extends num>(X),
  ]);
  show('and nothing below it', [
    isA<int Function<X extends num>(X)>(f),
    isA<X Function<X extends num>(num)>(f),
    isA<Never Function<X extends num>(X)>(f),
    isA<Future<num> Function<X extends num>(X)>(f),
    isA<num Function<X extends int>(X)>(f),
    isA<num Function(int)>(f),
  ]);
  show('null, if the bound has it', [
    isA<int? Function<X extends int?>(X)>(all[1]),
    isA<Object? Function<X>(X)>(all[2]),
    isA<int Function<X extends int?>(X)>(all[1]),
    isA<Object Function<X>(X)>(all[2]),
    isA<X Function<X extends int?>(X)>(all[1]),
  ]);
  show('a bound names parameters', [
    isA<Comparable<X> Function<X extends Comparable<X>>(X)>(all[3]),
    isA<Comparable<Object> Function<X extends Comparable<X>>(X)>(all[3]),
    isA<Iterable<A> Function<A, B extends List<A>>(A, {required B list})>(
      all[4],
    ),
    isA<List<B> Function<A, B extends List<A>>(A, {required B list})>(all[4]),
    isA<List<B> Function<A, B extends List<B>>(A, {required B list})>(all[4]),
  ]);

  show('the result of an inner function', [
    isA<void Function<Q>(Made<Q>, Q)>(more[0]),
    isA<void Function<Q>(Made<Never>, Q)>(more[0]),
    isA<void Function<Q>(Made<int>, Q)>(more[0]),
    isA<void Function<Q>(Paired<Q>, Q)>(more[1]),
    isA<void Function<Q>(Paired<int>, Q)>(more[1]),
  ]);
  show('what an inner function takes', [
    isA<void Function<Q>(Taken<Q>, Q)>(more[2]),
    isA<void Function<Q>(Taken<Never>, Q)>(more[2]),
    isA<void Function<Q>(Taken<Object?>, Q)>(more[2]),
    isA<void Function<Q>(Taken<int>, Q)>(more[2]),
  ]);
  show('three functions', [
    isA<void Function<Q>(Deep<Q>)>(more[3]),
    isA<void Function<Q>(Deep<int>)>(more[3]),
    isA<void Function(void Function<P>(void Function<Q>(Made<Q>, P)))>(more[4]),
    isA<
      void Function(
        void Function<P>(void Function<Q>(Source<Q Function<S>(S)>, P)),
      )
    >(more[4]),
  ]);
}
