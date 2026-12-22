part of 'core.dart';

/// A position between the elements of an iteration, first before all of them.
abstract interface class Iterator<E> {
  bool moveNext();

  /// The element that [moveNext] reached last, if it returned true.
  E get current;
}
