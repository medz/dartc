import 'dart:typed_data';

import 'package:dartc_syntax/dartc_syntax.dart';

/// Numbers by pairs of numbers. A pair that has none has 0.
final class PairTable() {
  /// The two numbers of each pair in one, with 1 added, because 0 is a free
  /// place. The length is a power of two.
  Int64List _pairs = Int64List(1 << 10);
  Uint32List _values = Uint32List(1 << 10);
  int _count = 0;

  int of(int first, int second) => _values[_placeOf(_pair(first, second))];

  void set(int first, int second, int value) {
    final pair = _pair(first, second);
    var at = _placeOf(pair);
    if (_pairs[at] == 0) {
      if (++_count * 2 > _pairs.length) {
        _spread();
        at = _placeOf(pair);
      }
      _pairs[at] = pair;
    }
    _values[at] = value;
  }

  static int _pair(int first, int second) => (first << 32 | second) + 1;

  int _placeOf(int pair) {
    final mask = _pairs.length - 1;
    var at = pair * 0x9e3779b97f4a7c15 >>> 32 & mask;
    while (_pairs[at] != 0 && _pairs[at] != pair) {
      at = at + 1 & mask;
    }
    return at;
  }

  void _spread() {
    final pairs = _pairs, values = _values;
    _pairs = Int64List(pairs.length * 2);
    _values = Uint32List(pairs.length * 2);
    for (var i = 0; i < pairs.length; i++) {
      if (pairs[i] == 0) continue;
      final at = _placeOf(pairs[i]);
      _pairs[at] = pairs[i];
      _values[at] = values[i];
    }
  }
}

/// Answers to a question about two numbers, of which it forgets some, since
/// asking again costs little and there can be millions of pairs.
final class PairAnswers() {
  /// The two numbers of a pair and below them the answer, 0 where none is.
  Int64List _all = Int64List(1 << 10);
  int _count = 0;

  static const _most = 1 << 17;

  /// The answer about [first] and [second], or null if it is not known.
  bool? of(int first, int second) {
    final known = _all[_placeOf(first, second)];
    return known >>> 2 == _pair(first, second) && known != 0
        ? known & 1 != 0
        : null;
  }

  bool set(int first, int second, bool answer) {
    var at = _placeOf(first, second);
    if (_all[at] == 0 && ++_count * 2 > _all.length && _all.length < _most) {
      _spread();
      at = _placeOf(first, second);
    }
    _all[at] = _pair(first, second) << 2 | 2 | (answer ? 1 : 0);
    return answer;
  }

  static int _pair(int first, int second) => first << 31 | second;

  int _placeOf(int first, int second) =>
      _place(_pair(first, second), _all.length - 1);

  static int _place(int pair, int mask) =>
      pair * 0x9e3779b97f4a7c15 >>> 32 & mask;

  void _spread() {
    final old = _all;
    _all = Int64List(old.length * 2);
    for (var i = 0; i < old.length; i++) {
      final known = old[i];
      if (known != 0) _all[_place(known >>> 2, _all.length - 1)] = known;
    }
  }
}

/// Lists of numbers, one behind the other. The place of an empty one is 0.
final class Lists([int length = 1 << 12]) {
  Uint32List _numbers = Uint32List(length);
  int _length = 1;

  int add(List<int> numbers) {
    if (numbers.isEmpty) return 0;
    final place = _length, end = place + 1 + numbers.length;
    if (end > _numbers.length) {
      _numbers = Uint32List(end * 2)..setRange(0, place, _numbers);
    }
    _numbers[place] = numbers.length;
    _numbers.setAll(place + 1, numbers);
    _length = end;
    return place;
  }

  /// All of them, with the counts.
  List<int> get numbers => Uint32List.sublistView(_numbers, 0, _length);

  int count(int place) => _numbers[place];
  int item(int place, int index) => _numbers[place + 1 + index];

  List<int> all(int place) =>
      Uint32List.sublistView(_numbers, place + 1, place + 1 + _numbers[place]);
}

/// Numbers by the number of what they belong to, which are 0 until they are
/// told.
final class Column() {
  Uint32List _numbers = Uint32List(1 << 10);

  int operator [](int index) => index < _numbers.length ? _numbers[index] : 0;

  void operator []=(int index, int value) {
    if (index >= _numbers.length) {
      _numbers = Uint32List(index * 2)..setRange(0, _numbers.length, _numbers);
    }
    _numbers[index] = value;
  }
}

/// Numbers by nodes that are close to each other.
final class NodeColumn() {
  Uint32List _numbers = Uint32List(0);

  /// The first node that has a place, or -1 before there is one.
  int _from = -1;

  int operator [](Node node) {
    final at = node.index - _from;
    return at < 0 || at >= _numbers.length ? 0 : _numbers[at];
  }

  /// Calls [see] with each node that has a number, in order.
  void each(void Function(Node node, int value) see) {
    for (var i = 0; i < _numbers.length; i++) {
      if (_numbers[i] != 0) see(Node(_from + i), _numbers[i]);
    }
  }

  void operator []=(Node node, int value) {
    if (_from < 0) {
      _from = node.index;
      _numbers = Uint32List(1 << 8);
    }
    final at = node.index - _from;
    if (at < 0 || at >= _numbers.length) _spread(node.index);
    _numbers[node.index - _from] = value;
  }

  void _spread(int index) {
    final length = _numbers.length;
    final from = index < _from ? (index - length).clamp(0, index) : _from;
    final last = _from + length - 1;
    final end = index > last ? index + length : last;
    final numbers = Uint32List(end - from + 1);
    numbers.setRange(_from - from, _from - from + length, _numbers);
    _numbers = numbers;
    _from = from;
  }
}
