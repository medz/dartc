/// The distinguished encoding rules of
/// [X.690](https://www.itu.int/rec/T-REC-X.690), which certificates use.
library;

import 'dart:typed_data';

import 'failure.dart';

/// Tags of values. Those from 0x80 have the meaning that their place gives
/// them.
abstract final class Tag() {
  static const boolean = 1;
  static const integer = 2;
  static const bitString = 3;
  static const octetString = 4;
  static const nothing = 5;
  static const identifier = 6;
  static const utf8String = 12;
  static const printableString = 19;
  static const ia5String = 22;
  static const utcTime = 23;
  static const generalizedTime = 24;
  static const sequence = 0x30;
  static const set = 0x31;
}

/// Reads values one after the other, from the start of some bytes to their
/// end.
///
/// A value has one encoding. Another one, such as a length with a zero in
/// front, throws [malformed], and so does a value that is not there. What
/// a value holds is never copied.
final class DerReader._(final Uint8List _bytes, var int _at, final int _end) {
  new(Uint8List bytes) : this._(bytes, 0, bytes.length);

  bool get isEmpty => _at == _end;

  /// The tag of the next value, or zero at the end.
  int get tag => isEmpty ? 0 : _bytes[_at];

  /// Checks that no value follows.
  void close() {
    if (!isEmpty) throw malformed;
  }

  /// Goes past the tag and the length of the next value, which must have the
  /// tag [expected], and gives the end of its contents.
  int _open(int expected) {
    final bytes = _bytes;
    var at = _at;
    if (_end - at < 2 || bytes[at] != expected) throw malformed;
    // The number of a tag may take more bytes, but not in a certificate.
    if (expected & 0x1f == 0x1f) throw malformed;
    var length = bytes[at + 1];
    at += 2;
    if (length > 0x7f) {
      // Without a length, an end would follow the contents.
      final count = length & 0x7f;
      if (count == 0 || count > 4 || _end - at < count) throw malformed;
      length = 0;
      for (var i = 0; i < count; i++) {
        length = length << 8 | bytes[at++];
      }
      if (length < 0x80 || length >> 8 * (count - 1) == 0) throw malformed;
    }
    if (length > _end - at) throw malformed;
    _at = at;
    return at + length;
  }

  /// Reads the values in the next value.
  DerReader read(int tag) {
    final end = _open(tag), inner = DerReader._(_bytes, _at, end);
    _at = end;
    return inner;
  }

  /// As [read], or null if the next value has another tag.
  DerReader? readIf(int tag) => this.tag == tag ? read(tag) : null;

  /// The contents of the next value.
  Uint8List value(int tag) {
    final end = _open(tag), start = _at;
    _at = end;
    return Uint8List.sublistView(_bytes, start, end);
  }

  /// The whole next value, with its tag and its length.
  Uint8List element([int? tag]) {
    final start = _at;
    _at = _open(tag ?? this.tag);
    return Uint8List.sublistView(_bytes, start, _at);
  }

  /// The next value, or false if it has another tag. Certificates exist that
  /// write a false which the rules leave out.
  bool boolean() {
    if (tag != Tag.boolean) return false;
    final bytes = value(Tag.boolean);
    if (bytes.length != 1 || bytes[0] != 0 && bytes[0] != 255) throw malformed;
    return bytes[0] != 0;
  }

  /// The bytes of the next value, a number of any size and sign.
  Uint8List integer() {
    final bytes = value(Tag.integer);
    if (bytes.isEmpty) throw malformed;
    // The first nine bits are not all the same.
    if (bytes.length > 1 && bytes[0] == (bytes[1] > 127 ? 255 : 0)) {
      throw malformed;
    }
    return bytes;
  }

  /// The bytes of the next value, a number above zero, from the highest one
  /// that is not zero.
  Uint8List positive() {
    final bytes = integer();
    if (bytes[0] > 127) throw malformed;
    if (bytes[0] != 0) return bytes;
    if (bytes.length == 1) throw malformed;
    return Uint8List.sublistView(bytes, 1);
  }

  /// The next value, a number from zero to [limit], which replaces a greater
  /// one.
  int count(int limit) {
    final bytes = integer();
    if (bytes[0] > 127) throw malformed;
    var number = 0;
    for (final byte in bytes) {
      number = number << 8 | byte;
      if (number > limit) return limit;
    }
    return number;
  }

  /// The bytes of the next value, a string of bits that fills them.
  Uint8List bits() {
    final bytes = value(Tag.bitString);
    if (bytes.isEmpty || bytes[0] != 0) throw malformed;
    return Uint8List.sublistView(bytes, 1);
  }

  /// The next value, a string of at most 16 bits that each have a name. The
  /// first is the highest of the result.
  int flags() {
    final bytes = value(Tag.bitString), length = bytes.length;
    if (length == 0 || length > 3 || bytes[0] > 7) throw malformed;
    if (length == 1) return bytes[0] == 0 ? 0 : throw malformed;
    // The bits that do not count are zero.
    if (bytes.last & (1 << bytes[0]) - 1 != 0) throw malformed;
    return bytes[1] << 8 | (length == 3 ? bytes[2] : 0);
  }

  /// The next value, a time of UTC, in seconds since 1970.
  int time() {
    final isShort = tag == Tag.utcTime;
    final text = value(isShort ? Tag.utcTime : Tag.generalizedTime);
    final length = isShort ? 13 : 15;
    if (text.length != length || text.last != 0x5a) throw malformed;
    // The century, the year in it, the month, the day, and so on.
    final parts = Uint8List(7);
    for (var i = isShort ? 1 : 0, at = 0; i < 7; i++, at += 2) {
      final high = text[at] - 0x30, low = text[at + 1] - 0x30;
      if (high < 0 || high > 9 || low < 0 || low > 9) throw malformed;
      parts[i] = 10 * high + low;
    }
    if (isShort) parts[0] = parts[1] < 50 ? 20 : 19;
    final year = 100 * parts[0] + parts[1], month = parts[2], day = parts[3];
    final hour = parts[4], minute = parts[5], second = parts[6];
    if (hour > 23 || minute > 59 || second > 59) throw malformed;
    return ((_dayOf(year, month, day) * 24 + hour) * 60 + minute) * 60 + second;
  }

  /// The days from the start of 1970 to a day of the calendar. `DateTime` would
  /// take a day that a month does not have, and brings the rules of all places.
  static int _dayOf(int year, int month, int day) {
    final isLeap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);
    if (month < 1 || month > 12 || day < 1) throw malformed;
    final length = month == 2
        ? (isLeap ? 29 : 28)
        : 30 + (month + month ~/ 8) % 2;
    if (day > length) throw malformed;
    // Years that start in March have the day of a leap year at their end.
    final years = month < 3 ? year - 1 : year, since = (month + 9) % 12;
    final days = 365 * years + years ~/ 4 - years ~/ 100 + years ~/ 400;
    return days + (153 * since + 2) ~/ 5 + day - 1 - 719468;
  }
}

/// What a certificate throws whose bytes are not what RFC 5280 says.
const malformed = TlsFailure(
  .badCertificate,
  'The certificate is not well formed.',
);

/// Whether the identifier [id] is that of [parent] and one more number below
/// 128.
bool isBelow(Uint8List id, List<int> parent) =>
    id.length == parent.length + 1 &&
    isSame(Uint8List.sublistView(id, 0, parent.length), parent);

/// Whether [a] and [b] are the same bytes.
bool isSame(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
