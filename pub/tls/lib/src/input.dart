/// Bytes that arrive in parts of any size.
library;

import 'dart:typed_data';

/// The bytes that arrived and that nobody has taken yet.
final class Input() {
  /// They are those from [_start] to [_end]. A list with room after them was
  /// made here. One without may belong to somebody else.
  var _bytes = Uint8List(0), _start = 0, _end = 0;

  /// More than most of what is taken at once, such as a record.
  static const _usual = 1 << 15;

  /// How many bytes there are.
  int get length => _end - _start;

  /// The byte after [index] others.
  int operator [](int index) => _bytes[_start + index];

  /// Adds the next [bytes], which must not change any more.
  void add(Uint8List bytes) {
    final rest = length, whole = rest + bytes.length;
    if (rest == 0) {
      _bytes = bytes;
      _start = 0;
    } else {
      if (_end + bytes.length > _bytes.length) {
        // Many small parts then find room, however long nobody takes them.
        final room = whole < _usual ? _usual : whole;
        _bytes = Uint8List(rest < _usual ? room : 2 * room)
          ..setRange(0, rest, _bytes, _start);
        _start = 0;
        _end = rest;
      }
      _bytes.setAll(_end, bytes);
    }
    _end = _start + whole;
  }

  /// Takes the first [count] bytes, or null if there are fewer. They may be
  /// part of what [add] got.
  Uint8List? take(int count) {
    if (length < count) return null;
    final start = _start;
    _start += count;
    return Uint8List.sublistView(_bytes, start, _start);
  }
}
