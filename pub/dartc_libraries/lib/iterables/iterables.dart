/// The lazy iterables, views and iterators behind the members of `Iterable`,
/// `List`, `Set` and `Map`. dart:core and dart:collection share them, and a
/// program sees only the public interfaces that they implement.
library;

import 'dart:collection';
import 'dart:math' show Random;

import 'package:dartc_libraries/primitives.dart';

part 'adapters.dart';
part 'cast.dart';
part 'filling.dart';
part 'generated.dart';
part 'hash.dart';
part 'hashed.dart';
part 'indexed.dart';
part 'sort.dart';
part 'text.dart';
part 'unmodifiable.dart';
part 'walker.dart';

/// An iterable that knows its length without going through its elements.
abstract interface class Sized<E>() implements Iterable<E>;

/// Whether reading the length of [elements] is cheap.
bool isSized(Iterable<Object?> elements) =>
    elements is List ||
    elements is Set ||
    elements is Sized ||
    elements is MappedIterable && isSized(elements._source);

/// An iterable that runs a function of the program to find its first element,
/// and again from the start to find its last.
abstract interface class Searched();

StateError noElement() => StateError('No element');
StateError tooMany() => StateError('Too many elements');

/// What `Map.update` throws without a value for a new key.
ArgumentError absentKey(Object? key) =>
    ArgumentError.value(key, 'key', 'Not in the map');
