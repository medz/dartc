part of 'collection.dart';

/// Tells whether an iterator has another element before it is taken.
final class HasNextIterator<E>(final Iterator<E> _source) {
  late bool _hasNext = _source.moveNext();

  bool get hasNext => _hasNext;

  E next() {
    if (!hasNext) throw noElement();
    final element = _source.current;
    _hasNext = _source.moveNext();
    return element;
  }
}
