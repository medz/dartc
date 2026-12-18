import 'dart:_heap/machine.dart' show addressOf, inlineStart, isSame;
import 'dart:_internal' show moveMemory, reachabilityFence;
import 'dart:_heap/objects.dart'
    show
        lengthOf,
        loadInt64,
        loadReference,
        loadUint16,
        loadUint8,
        storeInt64,
        storeReference,
        storeUint16,
        storeUint32,
        storeUint8;

/// What string interpolations with several parts do. Their parts are in an
/// array of their own, where each becomes its text before they are joined.
String _interpolate(List values) {
  final count = lengthOf(values);
  var length = 0, isNarrow = true;
  for (var i = 0; i < count; i++) {
    final part = loadReference(values, i);
    // Integers are written where they go.
    if (part is int) {
      length += _decimalLength(part);
      continue;
    }
    final text = unsafeCast<_StringBase>(
      part is String ? part : part.toString(),
    );
    storeReference(values, i, text);
    length += text.length;
    if (text is! _OneByteString && text.length > 0) isNarrow = false;
  }
  final _StringBase result = isNarrow
      ? _OneByteString._allocate(length)
      : _TwoByteString._allocate(length);
  var at = 0;
  for (var i = 0; i < count; i++) {
    final part = loadReference(values, i);
    if (part is int) {
      final digits = _decimalLength(part);
      _writeDecimal(result, at, part, digits);
      at += digits;
      continue;
    }
    final text = unsafeCast<_StringBase>(part);
    text._copyTo(result, at);
    at += text.length;
  }
  return result;
}

/// What string interpolations with one part do.
String _interpolateSingle(Object? value) =>
    _StringBase._interpolateSingle(value);

int _checkIndex(int index, int length, String name) {
  if (index < 0 || index >= length) _throwOutside(index, length, name);
  return index;
}

@patch
class _StringBase {
  @patch
  int get hashCode;

  @patch
  int get _identityHashCode => hashCode;

  @patch
  int get length;

  @patch
  int codeUnitAt(int index);

  /// The code unit at [index], which is one.
  int _unitAt(int index);

  /// Like the official runtime's.
  int _computeHash() {
    final length = this.length;
    var hash = 0;
    for (var i = 0; i < length; i++) {
      hash = (hash + _unitAt(i)) & 0xffffffff;
      hash = (hash + (hash << 10)) & 0xffffffff;
      hash ^= hash >> 6;
    }
    hash = (hash + (hash << 3)) & 0xffffffff;
    hash ^= hash >> 11;
    hash = (hash + (hash << 15)) & 0x3fffffff;
    return hash == 0 ? 1 : hash;
  }

  /// The strings of one byte, which are the same as literals.
  static const _single = [
    '\x00', '\x01', '\x02', '\x03', '\x04', '\x05', '\x06', '\x07', //
    '\x08', '\x09', '\x0a', '\x0b', '\x0c', '\x0d', '\x0e', '\x0f', //
    '\x10', '\x11', '\x12', '\x13', '\x14', '\x15', '\x16', '\x17', //
    '\x18', '\x19', '\x1a', '\x1b', '\x1c', '\x1d', '\x1e', '\x1f', //
    ' ', '!', '"', '#', '\$', '%', '&', '\'', //
    '(', ')', '*', '+', ',', '-', '.', '/', //
    '0', '1', '2', '3', '4', '5', '6', '7', //
    '8', '9', ':', ';', '<', '=', '>', '?', //
    '@', 'A', 'B', 'C', 'D', 'E', 'F', 'G', //
    'H', 'I', 'J', 'K', 'L', 'M', 'N', 'O', //
    'P', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', //
    'X', 'Y', 'Z', '[', '\\', ']', '^', '_', //
    '`', 'a', 'b', 'c', 'd', 'e', 'f', 'g', //
    'h', 'i', 'j', 'k', 'l', 'm', 'n', 'o', //
    'p', 'q', 'r', 's', 't', 'u', 'v', 'w', //
    'x', 'y', 'z', '{', '|', '}', '~', '\x7f', //
    '\x80', '\x81', '\x82', '\x83', '\x84', '\x85', '\x86', '\x87', //
    '\x88', '\x89', '\x8a', '\x8b', '\x8c', '\x8d', '\x8e', '\x8f', //
    '\x90', '\x91', '\x92', '\x93', '\x94', '\x95', '\x96', '\x97', //
    '\x98', '\x99', '\x9a', '\x9b', '\x9c', '\x9d', '\x9e', '\x9f', //
    '\xa0', '\xa1', '\xa2', '\xa3', '\xa4', '\xa5', '\xa6', '\xa7', //
    '\xa8', '\xa9', '\xaa', '\xab', '\xac', '\xad', '\xae', '\xaf', //
    '\xb0', '\xb1', '\xb2', '\xb3', '\xb4', '\xb5', '\xb6', '\xb7', //
    '\xb8', '\xb9', '\xba', '\xbb', '\xbc', '\xbd', '\xbe', '\xbf', //
    '\xc0', '\xc1', '\xc2', '\xc3', '\xc4', '\xc5', '\xc6', '\xc7', //
    '\xc8', '\xc9', '\xca', '\xcb', '\xcc', '\xcd', '\xce', '\xcf', //
    '\xd0', '\xd1', '\xd2', '\xd3', '\xd4', '\xd5', '\xd6', '\xd7', //
    '\xd8', '\xd9', '\xda', '\xdb', '\xdc', '\xdd', '\xde', '\xdf', //
    '\xe0', '\xe1', '\xe2', '\xe3', '\xe4', '\xe5', '\xe6', '\xe7', //
    '\xe8', '\xe9', '\xea', '\xeb', '\xec', '\xed', '\xee', '\xef', //
    '\xf0', '\xf1', '\xf2', '\xf3', '\xf4', '\xf5', '\xf6', '\xf7', //
    '\xf8', '\xf9', '\xfa', '\xfb', '\xfc', '\xfd', '\xfe', '\xff', //
  ];

  static String _ofUnit(int unit) {
    if (unit > 255) return _TwoByteString._allocate(1).._setAt(0, unit);
    return _single[unit];
  }

  @patch
  String operator [](int index) =>
      _ofUnit(_unitAt(_checkIndex(index, length, 'index')));

  @patch
  String operator +(String other) {
    final length = this.length, rest = other.length;
    if (length == 0) return other;
    if (rest == 0) return this;
    if (this is _OneByteString && other is _OneByteString) {
      final result = _OneByteString._allocate(length + rest);
      _copyTo(result, 0);
      unsafeCast<_OneByteString>(other)._copyTo(result, length);
      return result;
    }
    final result = _TwoByteString._allocate(length + rest);
    _copyTo(result, 0);
    unsafeCast<_StringBase>(other)._copyTo(result, length);
    return result;
  }

  @patch
  bool operator ==(Object other) {
    if (isSame(this, other)) return true;
    if (other is! _StringBase || length != other.length) return false;
    // Strings of the same width are equal if their bytes are.
    if ((this is _OneByteString) == (other is _OneByteString)) {
      return _haveSameBytes(this, other, lengthOf(this));
    }
    for (var i = 0; i < length; i++) {
      if (_unitAt(i) != other._unitAt(i)) return false;
    }
    return true;
  }

  @patch
  int compareTo(String other) {
    final that = unsafeCast<_StringBase>(other);
    final length = this.length, otherLength = that.length;
    final count = length < otherLength ? length : otherLength;
    // Two one-byte strings compare their bytes.
    if (this is _OneByteString && that is _OneByteString) {
      for (var i = 0; i < count; i++) {
        final unit = loadUint8(this, i), otherUnit = loadUint8(that, i);
        if (unit != otherUnit) return unit < otherUnit ? -1 : 1;
      }
    } else {
      for (var i = 0; i < count; i++) {
        final unit = _unitAt(i), otherUnit = that._unitAt(i);
        if (unit != otherUnit) return unit < otherUnit ? -1 : 1;
      }
    }
    return length < otherLength ? -1 : (length > otherLength ? 1 : 0);
  }

  /// Whether the first [bytes] of [a] and [b] are the same, eight at a time.
  static bool _haveSameBytes(_StringBase a, _StringBase b, int bytes) {
    var i = 0;
    for (; i + 8 <= bytes; i += 8) {
      if (loadInt64(a, i) != loadInt64(b, i)) return false;
    }
    for (; i < bytes; i++) {
      if (loadUint8(a, i) != loadUint8(b, i)) return false;
    }
    return true;
  }

  @patch
  int indexOf(Pattern pattern, [int start = 0]) {
    final length = this.length;
    if (start < 0 || start > length) {
      throw RangeError.range(start, 0, length, 'start');
    }
    if (pattern is! String) {
      for (var i = start; i <= length; i++) {
        if (pattern.matchAsPrefix(this, i) != null) return i;
      }
      return -1;
    }
    final other = unsafeCast<_StringBase>(pattern), count = other.length;
    if (count == 0) return start;
    // Only where the first code unit is found is the rest compared.
    final first = other._unitAt(0);
    for (var i = start; i <= length - count; i++) {
      if (_unitAt(i) == first && _hasAt(i, other, count)) return i;
    }
    return -1;
  }

  /// Whether the code units of [other] after its first, of which it has
  /// [count], follow [at].
  bool _hasAt(int at, _StringBase other, int count) {
    for (var i = 1; i < count; i++) {
      if (_unitAt(at + i) != other._unitAt(i)) return false;
    }
    return true;
  }

  /// Copies all code units into [to], from [at].
  void _copyTo(_StringBase to, int at) => _copyRange(to, at, 0, length);

  /// Copies the code units from [start] to [end] into [to], from [at].
  void _copyRange(_StringBase to, int at, int start, int end) {
    // Strings of the same width are copied eight bytes at a time.
    if (to is _OneByteString) {
      if (this is _OneByteString) return _copyBytes(to, at, start, end - start);
      for (var i = start; i < end; i++) {
        storeUint8(to, at + i - start, _unitAt(i));
      }
    } else if (this is _TwoByteString) {
      _copyBytes(to, at * 2, start * 2, (end - start) * 2);
    } else {
      for (var i = start; i < end; i++) {
        storeUint16(to, (at + i - start) * 2, _unitAt(i));
      }
    }
  }

  /// Copies [bytes] of this from the byte [from] into [to], from the byte [at].
  void _copyBytes(_StringBase to, int at, int from, int bytes) {
    // Longer copies go to the C library, which moves wider words.
    if (bytes >= 64) {
      moveMemory(
        addressOf(to) + inlineStart() + at,
        addressOf(this) + inlineStart() + from,
        bytes,
      );
      reachabilityFence(this);
      reachabilityFence(to);
      return;
    }
    var i = 0;
    for (; i + 8 <= bytes; i += 8) {
      storeInt64(to, at + i, loadInt64(this, from + i));
    }
    for (; i < bytes; i++) {
      storeUint8(to, at + i, loadUint8(this, from + i));
    }
  }

  /// The code units from [start] to [end], one byte each if they all fit.
  @patch
  String _substringUncheckedNative(int startIndex, int endIndex) {
    final length = endIndex - startIndex;
    var bits = 0;
    for (var i = startIndex; i < endIndex; i++) {
      bits |= _unitAt(i);
    }
    if (bits < 256) {
      final result = _OneByteString._allocate(length);
      for (var i = 0; i < length; i++) {
        storeUint8(result, i, _unitAt(startIndex + i));
      }
      return result;
    }
    final result = _TwoByteString._allocate(length);
    for (var i = 0; i < length; i++) {
      storeUint16(result, i * 2, _unitAt(startIndex + i));
    }
    return result;
  }

  @patch
  static String _createFromCodePoints(
    List<int> codePoints,
    int start,
    int end,
  ) {
    var length = 0, bits = 0;
    for (var i = start; i < end; i++) {
      final point = codePoints[i];
      if (point < 0 || point > 0x10ffff) throw ArgumentError(codePoints);
      bits |= point;
      length += point > 0xffff ? 2 : 1;
    }
    if (bits < 256) return _createOneByteString(codePoints, start, end - start);
    final result = _TwoByteString._allocate(length);
    var at = 0;
    for (var i = start; i < end; i++) {
      final point = codePoints[i];
      if (point > 0xffff) {
        result._setAt(at++, 0xd7c0 + (point >> 10));
        result._setAt(at++, 0xdc00 + (point & 0x3ff));
      } else {
        result._setAt(at++, point);
      }
    }
    return result;
  }

  @patch
  static String _concatRangeNative(List strings, int start, int end) {
    var length = 0, isNarrow = true;
    for (var i = start; i < end; i++) {
      final string = unsafeCast<_StringBase>(strings[i]);
      length += string.length;
      if (string is! _OneByteString && string.length > 0) isNarrow = false;
    }
    final _StringBase result = isNarrow
        ? _OneByteString._allocate(length)
        : _TwoByteString._allocate(length);
    var at = 0;
    for (var i = start; i < end; i++) {
      final string = unsafeCast<_StringBase>(strings[i]);
      string._copyTo(result, at);
      at += string.length;
    }
    return result;
  }

  @patch
  static String _joinReplaceAllOneByteResult(
    String base,
    List matches,
    int length,
  ) => _joinReplaceAllResult(base, matches, length, true);

  @patch
  static String _joinReplaceAllResult(
    String base,
    List matches,
    int length,
    bool replacementStringsAreOneByte,
  ) {
    final from = unsafeCast<_StringBase>(base);
    // Which width the result has is not seen, so it is wide if anything is.
    final _StringBase result =
        replacementStringsAreOneByte && from is _OneByteString
        ? _OneByteString._allocate(length)
        : _TwoByteString._allocate(length);
    var at = 0;
    for (var i = 0; i < matches.length; i++) {
      final part = matches[i];
      if (part is String) {
        final text = unsafeCast<_StringBase>(part);
        text._copyTo(result, at);
        at += text.length;
        continue;
      }
      // Slices are a negative number, or where they start and end.
      int start = part, end;
      if (start < 0) {
        final bits = -start;
        start = bits >> _lengthBits;
        end = start + (bits & _lengthMask);
      } else {
        end = matches[++i];
      }
      from._copyRange(result, at, start, end);
      at += end - start;
    }
    return result;
  }
}

@patch
@pragma('dartc:elements', 'bytes')
@pragma('dartc:role', 'latin1')
class _OneByteString {
  int _hash = 0;

  @patch
  int get hashCode {
    if (_hash == 0) _hash = _computeHash();
    return _hash;
  }

  /// Equal strings have equal hashes, so known hashes that differ tell
  /// strings apart without reading their bytes.
  @patch
  bool operator ==(Object other) {
    if (other is! _OneByteString) return super == other;
    if (isSame(this, other)) return true;
    final length = lengthOf(this), hash = _hash, otherHash = other._hash;
    if (lengthOf(other) != length) return false;
    if (hash != otherHash && hash != 0 && otherHash != 0) return false;
    return _StringBase._haveSameBytes(this, other, length);
  }

  int get length => lengthOf(this);
  int codeUnitAt(int index) =>
      loadUint8(this, _checkIndex(index, lengthOf(this), 'length'));
  int _unitAt(int index) => loadUint8(this, index);

  @patch
  String _substringUncheckedNative(int startIndex, int endIndex) {
    final length = endIndex - startIndex;
    final result = _OneByteString._allocate(length);
    for (var i = 0; i < length; i++) {
      storeUint8(result, i, loadUint8(this, startIndex + i));
    }
    return result;
  }

  @patch
  static _OneByteString _allocateFromOneByteList(
    List<int> list,
    int start,
    int end,
  ) {
    final result = _OneByteString._allocate(end - start);
    for (var i = start; i < end; i++) {
      storeUint8(result, i - start, list[i]);
    }
    return result;
  }
}

@patch
@pragma('dartc:elements', 'bytes')
@pragma('dartc:role', 'utf16')
class _TwoByteString {
  int _hash = 0;

  int get hashCode {
    if (_hash == 0) _hash = _computeHash();
    return _hash;
  }

  int get length => lengthOf(this) >> 1;
  int codeUnitAt(int index) =>
      loadUint16(this, _checkIndex(index, length, 'length') * 2);
  int _unitAt(int index) => loadUint16(this, index * 2);

  /// The code units from [startIndex] to [endIndex], one byte each if they
  /// all fit. Reads and narrows four code units at a time.
  String _substringUncheckedNative(int startIndex, int endIndex) {
    final length = endIndex - startIndex, from = startIndex * 2;
    var bits = 0, i = 0;
    for (; i + 4 <= length; i += 4) {
      bits |= loadInt64(this, from + i * 2);
    }
    for (; i < length; i++) {
      bits |= loadUint16(this, from + i * 2);
    }
    if (bits & 0xFF00FF00FF00FF00 != 0) {
      final result = _TwoByteString._allocate(length);
      _copyBytes(result, 0, from, length * 2);
      return result;
    }
    final result = _OneByteString._allocate(length);
    for (i = 0; i + 4 <= length; i += 4) {
      final units = loadInt64(this, from + i * 2);
      final low = units & 0xFF | units >>> 8 & 0xFF00;
      final high = units >>> 16 & 0xFF0000 | units >>> 24 & 0xFF000000;
      storeUint32(result, i, low | high);
    }
    for (; i < length; i++) {
      storeUint8(result, i, loadUint16(this, from + i * 2));
    }
    return result;
  }

  @patch
  static String _allocateFromTwoByteList(List<int> list, int start, int end) {
    final result = _TwoByteString._allocate(end - start);
    for (var i = start; i < end; i++) {
      storeUint16(result, (i - start) * 2, list[i]);
    }
    return result;
  }
}

/// Copies what is written at once into one string that grows, and is wider
/// once a wider code unit comes, so that nothing needs joining at the end.
@patch
class StringBuffer {
  /// The code units so far, in a string that only this buffer changes.
  _StringBase _units = _OneByteString._allocate(16);
  int _count = 0;

  @patch
  int get length => _count;

  @patch
  void write(Object? obj) =>
      _append(unsafeCast<_StringBase>(obj is String ? obj : obj.toString()));

  /// Adds [text]. Callers share this, as it is large.
  void _append(_StringBase text) {
    final count = text.length;
    if (count == 0) return;
    _reserve(count, text is! _OneByteString);
    text._copyTo(_units, _count);
    _count += count;
  }

  @patch
  void writeCharCode(int charCode) {
    if (charCode < 0 || charCode > 0x10ffff) {
      throw RangeError.range(charCode, 0, 0x10ffff);
    }
    if (charCode <= 0xffff) return _writeUnit(charCode);
    final bits = charCode - 0x10000;
    _writeUnit(0xd800 | bits >> 10);
    _writeUnit(0xdc00 | bits & 0x3ff);
  }

  void _writeUnit(int unit) {
    _reserve(1, unit > 0xff);
    final units = _units;
    units is _OneByteString
        ? storeUint8(units, _count, unit)
        : storeUint16(units, _count * 2, unit);
    _count++;
  }

  /// Makes room for [more] code units, which are wider than a byte if
  /// [isWide].
  void _reserve(int more, bool isWide) {
    if (isWide && _units is _OneByteString) _widen();
    if (_count + more > _units.length) _grow(_count + more);
  }

  /// Moves the units to a string of twice the length, or more if [needed].
  @pragma('vm:never-inline')
  void _grow(int needed) {
    final units = _units;
    var capacity = units.length * 2;
    while (capacity < needed) {
      capacity *= 2;
    }
    final _StringBase grown = units is _OneByteString
        ? _OneByteString._allocate(capacity)
        : _TwoByteString._allocate(capacity);
    units._copyRange(grown, 0, 0, _count);
    _units = grown;
  }

  /// Moves the units to a string of two bytes for each.
  @pragma('vm:never-inline')
  void _widen() {
    final units = _units, wide = _TwoByteString._allocate(units.length);
    units._copyRange(wide, 0, 0, _count);
    _units = wide;
  }

  @patch
  void writeln([Object? obj = ""]) {
    write(obj);
    _writeUnit(10);
  }

  @patch
  void clear() {
    _count = 0;
  }

  @patch
  String toString() {
    if (_count == 0) return '';
    final units = _units;
    final _StringBase result = units is _OneByteString
        ? _OneByteString._allocate(_count)
        : _TwoByteString._allocate(_count);
    units._copyRange(result, 0, 0, _count);
    return result;
  }

  @patch
  static String _create(Uint16List buffer, int length, bool isLatin1) =>
      isLatin1
      ? _OneByteString._allocateFromOneByteList(buffer, 0, length)
      : _TwoByteString._allocateFromTwoByteList(buffer, 0, length);
}
