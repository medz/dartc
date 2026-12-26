part of 'iterables.dart';

/// The body of a function with `sync*`. It gets the iterator that it runs for,
/// which has the type of its elements.
typedef GeneratedBody = Suspended<GeneratedIterator<Object?>, bool>;

/// What a function with `sync*` returns. [_start] makes the call of its body
/// for each iterator, so that none sees how far another one has come.
final class GeneratedIterable<E>(final Suspended<Object?, GeneratedBody> _start)
    extends Iterable<E> {
  @override
  Iterator<E> get iterator => GeneratedIterator<E>(_start.resume(null));
}

/// Runs the body as far as its next `yield`, which writes [_current] and gives
/// true. The end of the body gives false, and so does a `yield*`, after which
/// the body that it names runs in place of the one before. So an element takes
/// as long from a body that many others wait for as from one alone.
final class GeneratedIterator<E>(var GeneratedBody _body)
    implements Iterator<E> {
  E? _current;
  var _state = _alone;

  /// The bodies that wait for the end of [_body]. Only a `yield*` makes one, so
  /// that a program without it has nothing of what they do.
  _Outer? _outer;

  /// What the last body threw, for the one that waits for it.
  _Failure? _failure;

  /// Whether [_body] has none that waits for it, has one, or ended.
  static const _alone = 0, _within = 1, _done = 2;

  @override
  E get current => _current as E;

  @override
  bool moveNext() {
    if (_state != _alone) return _outer?._resume(this) ?? false;
    try {
      if (_body.resume(this)) return true;
    } catch (_) {
      _finish();
      rethrow;
    }
    if (_state != _alone) return _outer?._enter(this) ?? false;
    _finish();
    return false;
  }

  void _finish() {
    _state = _done;
    _current = null;
  }
}

/// A body that waits for the end of another one, and those that wait for it.
final class _Outer(final GeneratedBody _body, final _Outer? _next) {
  /// Whether the other one has not run yet.
  bool _isNew = true;

  bool _enter(GeneratedIterator<Object?> iterator) {
    _isNew = false;
    return _resume(iterator);
  }

  /// Runs the body of [iterator] and, where one stops without an element, the
  /// next one, until one gives an element. The first one ends it, with what it
  /// threw.
  bool _resume(GeneratedIterator<Object?> iterator) {
    while (true) {
      try {
        if (iterator._body.resume(iterator)) return true;
      } catch (error, stackTrace) {
        iterator._failure = _Failure(error, stackTrace);
      }
      final outer = iterator._outer;
      if (outer == null) break;
      if (outer._isNew) {
        outer._isNew = false;
      } else {
        iterator
          .._body = outer._body
          .._outer = outer._next;
        if (outer._next == null) iterator._state = GeneratedIterator._alone;
      }
    }
    iterator._finish();
    _throwFailure(iterator);
    return false;
  }
}

final class _Failure(final Object _error, final StackTrace _stackTrace);

/// Lets the body that gives [elements] run next, in place of the one that calls
/// this and then stops. If they are not [areGenerated] by one that writes them
/// as this one does, they get a body that takes them one by one.
// ignore: unused_element
void _enterBody<E>(
  GeneratedIterator<E> iterator,
  Iterable<E> elements,
  bool areGenerated,
) {
  final generated = areGenerated ? elements : _elementsOf(elements);
  final body = (generated as GeneratedIterable<E>)._start.resume(null);
  iterator
    .._outer = _Outer(iterator._body, iterator._outer)
    .._body = body
    .._state = GeneratedIterator._within;
}

/// Throws what a body did not catch, where the one that waited for it goes on.
void _throwFailure<E>(GeneratedIterator<E> iterator) {
  final failure = iterator._failure;
  if (failure == null) return;
  iterator._failure = null;
  Error.throwWithStackTrace(failure._error, failure._stackTrace);
}

/// The elements of an iterable of another class, for `yield*`.
Iterable<E> _elementsOf<E>(Iterable<E> elements) sync* {
  for (final element in elements) {
    yield element;
  }
}
