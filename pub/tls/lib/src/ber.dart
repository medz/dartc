/// The basic encoding rules of
/// [X.690](https://www.itu.int/rec/T-REC-X.690), which files of keys may use.
library;

import 'dart:typed_data';

import 'der.dart';

/// The value in [bytes] as a [DerReader] takes it: each length is known at the
/// start and as short as can be, and each string of bytes is in one part.
///
/// What a string of bytes holds stays as it is, even if it is a value too.
Uint8List derOf(Uint8List bytes) {
  final reader = _BerReader(bytes);
  final value = reader._next(0);
  if (reader._at != bytes.length) throw malformed;
  return value;
}

final class _BerReader(final Uint8List _bytes) {
  var _at = 0;

  static const _isMade = 0x20;

  /// No file nests values deeper, and each level takes a part of the stack.
  static const _mostLevels = 32;

  int _byte() => _at < _bytes.length ? _bytes[_at++] : throw malformed;

  /// The value that starts here, in [level] others.
  Uint8List _next(int level) {
    final tag = _byte();
    if (tag & 0x1f == 0x1f || level > _mostLevels) throw malformed;
    var length = _byte();
    final isOpen = length == 0x80;
    if (length > 0x80) {
      final count = length & 0x7f;
      length = 0;
      for (var i = 0; i < count; i++) {
        length = length << 8 | _byte();
        if (length > _bytes.length) throw malformed;
      }
    }
    final end = isOpen ? _bytes.length : _at + length;
    if (end > _bytes.length) throw malformed;
    if (tag & _isMade == 0) {
      if (isOpen) throw malformed;
      final contents = Uint8List.sublistView(_bytes, _at, end);
      _at = end;
      return _written(tag, contents);
    }
    final isString = tag == Tag.octetString | _isMade, parts = BytesBuilder();
    while (isOpen || _at < end) {
      // Two zeros are the end of what does not tell its length.
      if (isOpen && _at + 1 < end && _bytes[_at] == 0 && _bytes[_at + 1] == 0) {
        _at += 2;
        break;
      }
      final part = _next(level + 1);
      parts.add(isString ? DerReader(part).value(Tag.octetString) : part);
    }
    if (!isOpen && _at != end) throw malformed;
    return _written(isString ? Tag.octetString : tag, parts.takeBytes());
  }

  static Uint8List _written(int tag, Uint8List contents) {
    final length = contents.length;
    var count = 0;
    while (length >>> 8 * count != 0) {
      count++;
    }
    if (length < 0x80) count = 0;
    final value = Uint8List(2 + count + length)
      ..[0] = tag
      ..[1] = count == 0 ? length : 0x80 | count
      ..setAll(2 + count, contents);
    for (var i = 0; i < count; i++) {
      value[2 + i] = length >>> 8 * (count - 1 - i);
    }
    return value;
  }
}
