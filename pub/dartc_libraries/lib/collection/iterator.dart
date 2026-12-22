part of 'collection.dart';

final class HasNextIterator<E> {
  external new(Iterator<E> iterator);
  external bool get hasNext;
  external E next();
}
