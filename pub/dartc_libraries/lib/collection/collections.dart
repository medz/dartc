part of 'collection.dart';

/// A view of a list that cannot be changed through it.
class UnmodifiableListView<E>(final Iterable<E> _source)
    extends ListBase<E>
    with FixedLength<E>, UnmodifiableElements<E> {
  @override
  List<R> cast<R>() => UnmodifiableListView<R>(_source.cast<R>());
  @override
  int get length => _source.length;
  @override
  E operator [](int index) => _source.elementAt(index);
}
