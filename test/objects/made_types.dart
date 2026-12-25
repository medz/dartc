// A program shares the types that it makes at run time, so each has to be right
// for all that ask for it: after many others, inside others, and with or
// without null.
// [Normalization](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/resources/type-system/normalization.md)
import 'dart:async';

final class Of<T> {
  Type get type => T;
  bool holds(Object? value) => value is T;
  bool holdsOrNull(Object? value) => value is T?;

  Of<List<T>> get list => Of();
  Of<T?> get orNull => Of();
  Of<FutureOr<T>> get futureOr => Of();
  Of<FutureOr<T>?> get futureOrNull => Of();
  Of<Map<T, List<T?>>> get map => Of();
  Of<(T, int)> get pair => Of();
  Of<(T, T, {T? last})> get triple => Of();
  Of<T Function(T, [T?])> get function => Of();
  Of<T Function<S extends T>(S)> get generic => Of();
}

/// More types than are kept, each made of the one before.
void _makeMany<T>(int depth, List<Of<Object?>> into) {
  into.add(Of<T>());
  if (depth == 0) return;
  depth.isEven ? _makeMany<List<T>>(depth - 1, into) : _next<T>(depth, into);
}

void _next<T>(int depth, List<Of<Object?>> into) =>
    _makeMany<Map<T, int>>(depth - 1, into);

void _show<T>() {
  final of = Of<T>();
  print(
    [
      of.list,
      of.orNull,
      of.futureOr,
      of.futureOrNull,
      of.futureOr.orNull,
      of.orNull.futureOr,
      of.map,
      of.pair.list,
      of.triple,
      of.function,
      of.generic,
    ].map((of) => '${of.type}').join('\n'),
  );
}

void main() {
  _show<int>();
  _show<Object>();
  _show<Null>();
  _show<Never>();
  _show<FutureOr<String?>>();

  final once = <Of<Object?>>[], again = <Of<Object?>>[];
  for (final all in [once, again]) {
    _makeMany<(int, String)>(59, all);
    _makeMany<String>(59, all);
    _makeMany<Symbol?>(59, all);
    _makeMany<Object>(59, all);
    _makeMany<FutureOr<String>>(59, all);
  }
  var equal = 0, texts = 0, hashes = 0;
  for (var i = 0; i < once.length; i++) {
    final a = once[i].type, b = again[i].type;
    if (a == b) equal++;
    if (a.hashCode == b.hashCode) hashes++;
    if ('$a' == '$b') texts++;
  }
  print('${once.length} $equal $hashes $texts');
  print({for (final of in once) of.type}.length);

  // A type with null and the same one without it are asked for in turns.
  for (var i = 0; i < 2; i++) {
    final list = Of<int>().list, orNull = list.orNull;
    print([
      list.holds(<int>[]),
      list.holds(null),
      list.holdsOrNull(null),
      orNull.holds(null),
      orNull.holds(<int>[1]),
      orNull.holds(<num>[1]),
      orNull.list.holds(<List<int>>[]),
      orNull.list.holds(<List<num>>[]),
      list.futureOr.holds(Future<List<int>>.value([])),
      list.futureOr.holds(Future<List<Object>>.value([])),
      list.futureOrNull.holds(null),
      list.pair.holds((<int>[], 1)),
      list.pair.holds((<num>[], 1)),
    ]);
  }
}
