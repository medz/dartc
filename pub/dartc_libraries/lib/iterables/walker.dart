part of 'iterables.dart';

/// Goes through the elements of a source. It reads a list where it is, as a
/// loop does, and asks another source for its iterator.
abstract base class Walker<S>._(
  var Iterator<Object?> _walked,
  var int _length,
) {
  /// How many elements of a list were read.
  int _read = 0;
  S? _value;

  new(Iterable<S> source) : this._from(startWalk<Object?>(source));
  new _from((Iterator<Object?>, int) start) : this._(start.$1, start.$2);

  /// Goes on with [source].
  void walk(Iterable<S> source) {
    final (walked, length) = startWalk<Object?>(source);
    _walked = walked;
    _length = length;
    _read = 0;
  }

  /// Whether there is another element, which [value] gives then.
  bool advance() {
    final (index, value) = nextIn<S>(
      known<Iterator<S>>(_walked),
      _length,
      _read,
    );
    if (index == 0) {
      rare();
      return _advance();
    }
    _value = value;
    _read = index;
    return true;
  }

  /// Passes [count] elements, or those that are left, without reading them.
  void pass(int count) {
    final length = _length;
    if (length < 0) {
      final source = known<Iterator<S>>(_walked);
      while (count > 0 && source.moveNext()) {
        count--;
      }
    } else {
      final left = length - _read;
      _read += count < left ? count : left;
    }
  }

  /// The same for an iterator, and at the end of a list.
  bool _advance() {
    final (index, value) = restOf<S>(known<Iterator<S>>(_walked), _length);
    _value = value;
    return index != 0;
  }

  /// The element that [advance] found, or an error after the end.
  S get value => _value as S;

  /// The element that [advance] just found.
  S get found => held<S>(_value);
}
