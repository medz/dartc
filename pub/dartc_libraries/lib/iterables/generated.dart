part of 'iterables.dart';

/// What a function with `sync*` returns. [_start] makes the call of its body
/// for each iterator, so that none sees how far another one has come.
final class GeneratedIterable<E>(
  final Suspended<Object?, Suspended<GeneratedIterator<E>, bool>> _start,
) extends Iterable<E> {
  @override
  Iterator<E> get iterator => GeneratedIterator<E>(_start.resume(null));
}

/// Runs the body as far as its next `yield`, which writes [_current] and
/// gives true. The end of the body gives false.
final class GeneratedIterator<E>(
  final Suspended<GeneratedIterator<E>, bool> _body,
) implements Iterator<E> {
  E? _current;
  bool _isDone = false;

  @override
  E get current => _current as E;

  @override
  bool moveNext() {
    if (_isDone) return false;
    try {
      if (_body.resume(this)) return true;
    } catch (_) {
      _finish();
      rethrow;
    }
    _finish();
    return false;
  }

  void _finish() {
    _isDone = true;
    _current = null;
  }
}
