part of 'collection.dart';

/// Elements that hold their own links, so each is in one list at most.
base class LinkedList<E extends LinkedListEntry<E>>() extends Iterable<E> {
  E? _first;
  E? _last;
  int _length = 0;

  /// Tells an iterator that the links changed.
  int _changes = 0;

  void addFirst(E entry) => _insert(null, entry, _first);
  void add(E entry) => _insert(_last, entry, null);
  void addAll(Iterable<E> entries) => entries.forEach(add);

  void _insert(E? previous, E entry, E? next) {
    if (entry._list != null) throw StateError('The entry is in a list');
    entry
      .._list = this
      .._previous = previous
      .._next = next;
    _join(previous, entry);
    _join(entry, next);
    _length++;
    _changes++;
  }

  void _join(E? previous, E? next) {
    if (previous == null) {
      _first = next;
    } else {
      previous._next = next;
    }
    if (next == null) {
      _last = previous;
    } else {
      next._previous = previous;
    }
  }

  bool remove(E entry) {
    if (!contains(entry)) return false;
    entry.unlink();
    return true;
  }

  void _remove(LinkedListEntry<E> entry) {
    _join(entry._previous, entry._next);
    entry._leave();
    _length--;
    _changes++;
  }

  void clear() {
    for (E? entry = _first; entry != null;) {
      final next = entry._next;
      entry._leave();
      entry = next;
    }
    _first = null;
    _last = null;
    _length = 0;
    _changes++;
  }

  @override
  bool contains(Object? element) =>
      element is LinkedListEntry && identical(element.list, this);
  @override
  Iterator<E> get iterator => _LinkedListIterator<E>(this);
  @override
  int get length => _length;
  @override
  bool get isEmpty => _length == 0;
  @override
  E get first => _first ?? (throw noElement());
  @override
  E get last => _last ?? (throw noElement());
  @override
  E get single => _length > 1 ? throw tooMany() : first;
}

final class _LinkedListIterator<E extends LinkedListEntry<E>>(
  final LinkedList<E> _list,
) implements Iterator<E> {
  final int _changes = _list._changes;
  E? _next = _list._first;
  E? _current;

  @override
  bool moveNext() {
    if (_list._changes != _changes) throw ConcurrentModificationError(_list);
    final entry = _current = _next;
    _next = entry?._next;
    return entry != null;
  }

  @override
  E get current => _current as E;
}

abstract base mixin class LinkedListEntry<E extends LinkedListEntry<E>>() {
  LinkedList<E>? _list;
  E? _next;
  E? _previous;

  LinkedList<E>? get list => _list;
  E? get next => _next;
  E? get previous => _previous;

  void unlink() => _listOrThrow._remove(this);
  void insertAfter(E entry) => _listOrThrow._insert(this as E, entry, _next);
  void insertBefore(E entry) =>
      _listOrThrow._insert(_previous, entry, this as E);

  LinkedList<E> get _listOrThrow =>
      _list ?? (throw StateError('The entry is not in a list'));

  void _leave() {
    _list = null;
    _next = null;
    _previous = null;
  }
}
