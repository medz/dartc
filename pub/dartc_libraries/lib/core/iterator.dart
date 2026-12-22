part of 'core.dart';

abstract interface class Iterator<E> {
  bool moveNext();
  E get current;
}
