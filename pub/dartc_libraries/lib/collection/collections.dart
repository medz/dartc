part of 'collection.dart';

class UnmodifiableListView<E> extends ListBase<E> {
  external new(Iterable<E> source);
  @override
  external List<R> cast<R>();
  @override
  external int get length;
  @override
  external set length(int length);
  @override
  external void operator []=(int index, E value);
  @override
  external E operator [](int index);
}
