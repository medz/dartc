part of 'core.dart';

/// Characters of ASCII, as the bits of those below 64 and of the others.
final class const _UriSet(final int _low, final int _high) {
  /// Letters, digits and `-._~`.
  static const unreserved = _UriSet(0x03ff600000000000, 0x47fffffe87fffffe);

  /// Letters, digits and `+-.`, and these without the capital letters.
  static const scheme = _UriSet(0x03ff680000000000, 0x07fffffe07fffffe);
  static const lowerScheme = _UriSet(0x03ff680000000000, 0x07fffffe00000000);

  // What each part can have besides escapes. All have [unreserved] and
  // ``!$&'()*+,;=``.

  static const host = _UriSet(0x2bff7fd200000000, 0x47fffffe87fffffe);
  static const lowerHost = _UriSet(0x2bff7fd200000000, 0x47fffffe80000000);

  /// Also `:`.
  static const userInfo = _UriSet(0x2fff7fd200000000, 0x47fffffe87fffffe);

  /// Also `:@`.
  static const segment = _UriSet(0x2fff7fd200000000, 0x47fffffe87ffffff);

  /// Also `:@/`.
  static const path = _UriSet(0x2fffffd200000000, 0x47fffffe87ffffff);

  /// Also `:@/?`. A fragment and the content of a `data:` URI have it too.
  static const query = _UriSet(0xafffffd200000000, 0x47fffffe87ffffff);

  /// What encodeURIComponent and encodeURI of ECMAScript leave as it is:
  /// [unreserved] with ``!*'()``, and [query] with `#`.
  static const component = _UriSet(0x03ff678200000000, 0x47fffffe87fffffe);
  static const full = _UriSet(0xafffffda00000000, 0x47fffffe87ffffff);

  /// A token of RFC 2045 without the characters that a URI has to escape:
  /// letters, digits and ``!$&'*+-._~``.
  static const token = _UriSet(0x03ff6cd200000000, 0x47fffffe87fffffe);

  /// The delimiters `#`, `?#`, `/?#`, `:/?#` and `:/?#[]@`.
  static const fragmentStart = _UriSet(0x0000000800000000, 0);
  static const pathEnd = _UriSet(0x8000000800000000, 0);
  static const authorityEnd = _UriSet(0x8000800800000000, 0);
  static const schemeEnd = _UriSet(0x8400800800000000, 0);
  static const delimiters = _UriSet(0x8400800800000000, 0x28000001);

  bool has(int unit) =>
      unit < 0x80 && (unit < 64 ? _low : _high) >>> (unit & 63) & 1 != 0;

  /// Where [text] has the first unit from [start] to [end] that is not in this
  /// set, or [end].
  int endIn(String text, int start, int end) => _find(text, start, end, 0);

  /// Where [text] has the first unit from [start] to [end] that is in this set,
  /// or [end].
  int startIn(String text, int start, int end) => _find(text, start, end, 1);

  /// Where [text] has the first unit from [start] to [end] whose bit is
  /// [wanted], or [end]. As [has], but without a call for each narrow unit.
  int _find(String text, int start, int end, int wanted) {
    var at = start;
    if (!isNarrow(text)) {
      while (at < end && has(wideUnitAt(text, at)) != (wanted == 1)) {
        at++;
      }
      return at;
    }
    // The bits of the units to find, so that no trip has to compare them.
    final other = wanted - 1, low = _low ^ other, high = _high ^ other;
    while (at < end) {
      final unit = narrowUnitAt(text, at);
      final bits = unit < 64
          ? low
          : unit < 0x80
          ? high
          : other;
      if (bits >>> (unit & 63) & 1 != 0) break;
      at++;
    }
    return at;
  }

  /// Where the text from [start] to [end] stops being a component of this set
  /// in its normal form, or [end].
  int normalEnd(String text, int start, int end) {
    var at = endIn(text, start, end);
    while (at < end && _isNormalEscape(text, at, end)) {
      at = endIn(text, at + 3, end);
    }
    return at;
  }
}

/// [text] in UTF-8, with an escape for each byte that is not in [set].
String _escaped(String text, _UriSet set) =>
    set.endIn(text, 0, text.length) == text.length
    ? text
    : _escapedBytes(utf8.encode(text), set, false);

String _escapedBytes(List<int> bytes, _UriSet set, bool plusForSpace) {
  final result = StringBuffer();
  for (final byte in bytes) {
    if (set.has(byte)) {
      result.writeCharCode(byte);
    } else if (plusForSpace && byte == 0x20) {
      result.writeCharCode(0x2b);
    } else {
      _writeEscape(result, byte);
    }
  }
  return result.toString();
}

void _writeEscape(StringBuffer result, int byte) => result
  ..writeCharCode(0x25)
  ..writeCharCode(_upperDigit(byte >>> 4))
  ..writeCharCode(_upperDigit(byte & 0xf));

int _upperDigit(int digit) => digit < 10 ? 0x30 + digit : 0x37 + digit;

/// The byte of the escape at [at], or -1 if there is none.
int _escapeAt(String text, int at, int end) {
  if (at + 3 > end || text.codeUnitAt(at) != 0x25) return -1;
  final high = _digitValue(text.codeUnitAt(at + 1));
  final low = _digitValue(text.codeUnitAt(at + 2));
  return high < 16 && low < 16 ? high << 4 | low : -1;
}

/// Decodes the escapes of [text] with [encoding].
String _unescaped(String text, Encoding encoding, bool spaceForPlus) {
  final length = text.length;
  var at = 0;
  for (; at < length; at++) {
    final unit = text.codeUnitAt(at);
    if (unit == 0x25 || spaceForPlus && unit == 0x2b) break;
  }
  if (at == length) return text;

  final bytes = Uint8List(length);
  var count = 0;
  for (var i = 0; i < length;) {
    final unit = text.codeUnitAt(i);
    if (unit == 0x25) {
      final byte = _escapeAt(text, i, length);
      if (byte < 0) throw ArgumentError.value(text, null, 'No escape at $i');
      bytes[count++] = byte;
      i += 3;
      continue;
    }
    if (unit > 0x7f) {
      throw ArgumentError.value(text, null, 'Not an ASCII character at $i');
    }
    bytes[count++] = spaceForPlus && unit == 0x2b ? 0x20 : unit;
    i++;
  }
  return encoding.decode(Uint8List.sublistView(bytes, 0, count));
}

/// [text] with escapes only where a component of [set] needs them.
String _component(String text, _UriSet set) =>
    _normalComponent(text, 0, text.length, set) ?? text;

/// The normal form of the text from [start] to [end], or null if it is this
/// text. Escapes have upper case digits and stand for no unreserved character.
/// A `%` that begins no escape is escaped, and a backslash in a path is a
/// slash.
String? _normalComponent(String text, int start, int end, _UriSet set) {
  var at = set.normalEnd(text, start, end);
  if (at == end) return null;

  final result = StringBuffer(text.substring(start, at));
  while (at < end) {
    final unit = text.codeUnitAt(at);
    final escape = _escapeAt(text, at, end);
    if (escape >= 0) {
      if (_UriSet.unreserved.has(escape)) {
        result.writeCharCode(escape);
      } else {
        _writeEscape(result, escape);
      }
      at += 3;
      continue;
    }
    final from = at++;
    if (set.has(unit)) {
      result.writeCharCode(unit);
    } else if (unit == 0x5c && set == _UriSet.path) {
      result.writeCharCode(0x2f);
    } else {
      if (unit & 0xfc00 == 0xd800 &&
          at < end &&
          text.codeUnitAt(at) & 0xfc00 == 0xdc00) {
        at++;
      }
      for (final byte in utf8.encode(text.substring(from, at))) {
        _writeEscape(result, byte);
      }
    }
  }
  return result.toString();
}

bool _isNormalEscape(String text, int at, int end) {
  final byte = _escapeAt(text, at, end);
  return byte >= 0 &&
      !_UriSet.unreserved.has(byte) &&
      text.codeUnitAt(at + 1) == _upperDigit(byte >>> 4) &&
      text.codeUnitAt(at + 2) == _upperDigit(byte & 0xf);
}
