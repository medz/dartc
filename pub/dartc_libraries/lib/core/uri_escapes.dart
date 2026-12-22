part of 'core.dart';

/// Which characters each part of a URI can have besides escapes, as sets of
/// bits in a table by unit.
abstract final class _UriClass {
  static const unreserved = 1;
  static const scheme = 2;
  static const userInfo = 4;
  static const host = 8;
  static const segment = 16;
  static const path = 32;

  /// Also for a fragment and the content of a `data:` URI.
  static const query = 64;

  /// What encodeURIComponent and encodeURI of ECMAScript leave as it is.
  static const component = 128;
  static const full = 256;

  /// A token of RFC 2045 without the characters that a URI has to escape.
  static const token = 512;

  static final Bytes _sets = _table();

  static bool has(int unit, int set) =>
      unit < 0x80 && _sets.getUint16(2 * unit) & set != 0;

  static Bytes _table() {
    final table = Bytes(256);
    void add(String characters, int sets) {
      for (var i = 0; i < characters.length; i++) {
        final at = 2 * characters.codeUnitAt(i);
        table.set16(at, table.getUint16(at) | sets);
      }
    }

    add('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789', -1);
    const inUri = userInfo | host | segment | path | query;
    add('-._~', unreserved | inUri | full);
    add(r"!$&'()*+,;=", inUri | full);
    add('+-.', scheme);
    add(':', userInfo | segment | path | query | full);
    add('@', segment | path | query | full);
    add('/', path | query | full);
    add('?', query | full);
    add('#', full);
    add("-_.!~*'()", component);
    add(r"!$&'*+-._~", token);
    return table;
  }
}

/// Whether [text] has only characters of [set].
bool _isAllowed(String text, int set) {
  for (var i = 0; i < text.length; i++) {
    if (!_UriClass.has(text.codeUnitAt(i), set)) return false;
  }
  return true;
}

/// [text] in UTF-8, with an escape for each byte that is not in [set].
String _escaped(String text, int set) =>
    _isAllowed(text, set) ? text : _escapedBytes(utf8.encode(text), set, false);

String _escapedBytes(List<int> bytes, int set, bool plusForSpace) {
  final result = StringBuffer();
  for (final byte in bytes) {
    if (_UriClass.has(byte, set)) {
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
String _component(String text, int set) =>
    _normalComponent(text, 0, text.length, set) ?? text;

/// The normal form of the text from [start] to [end], or null if it is this
/// text. Escapes have upper case digits and stand for no unreserved character.
/// A `%` that begins no escape is escaped, and a backslash in a path is a
/// slash.
String? _normalComponent(String text, int start, int end, int set) {
  var at = start;
  while (at < end) {
    if (_UriClass.has(text.codeUnitAt(at), set)) {
      at++;
    } else if (_isNormalEscape(text, at, end)) {
      at += 3;
    } else {
      break;
    }
  }
  if (at == end) return null;

  final result = StringBuffer(text.substring(start, at));
  while (at < end) {
    final unit = text.codeUnitAt(at);
    final escape = _escapeAt(text, at, end);
    if (escape >= 0) {
      if (_UriClass.has(escape, _UriClass.unreserved)) {
        result.writeCharCode(escape);
      } else {
        _writeEscape(result, escape);
      }
      at += 3;
      continue;
    }
    final from = at++;
    if (_UriClass.has(unit, set)) {
      result.writeCharCode(unit);
    } else if (unit == 0x5c && set == _UriClass.path) {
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
      !_UriClass.has(byte, _UriClass.unreserved) &&
      text.codeUnitAt(at + 1) == _upperDigit(byte >>> 4) &&
      text.codeUnitAt(at + 2) == _upperDigit(byte & 0xf);
}
