part of 'core.dart';

abstract interface class StackTrace {
  static const StackTrace empty = _StringStackTrace('');
  StackTrace();
  factory StackTrace.fromString(String stackTraceString) = _StringStackTrace;
  static StackTrace get current => _CallTrace(frameRecord());
  String toString();
}

final class _StringStackTrace implements StackTrace {
  final String _text;

  const _StringStackTrace(this._text);

  String toString() => _text;
}

StackTrace _traceFrom(StackTrace? given, int record) =>
    given ?? _CallTrace(record);

/// The trace of the throw that is on its way to a handler.
StackTrace? _onItsWay;
void _keepTrace(StackTrace? trace) => _onItsWay = trace;
StackTrace? _keptTrace() => _onItsWay;

/// The calls that had not returned when it was made, the last one first. C
/// around them ends it. Most traces are never read, so it only keeps where the
/// calls return to.
final class _CallTrace implements StackTrace {
  final Bytes _addresses;

  _CallTrace(int record) : _addresses = _around(record);

  static Bytes _around(int record) {
    final addresses = Bytes.unset(8 * _countAround(record));
    for (var at = 0; at < addresses.length; at += 8) {
      addresses.set64(at, loadInt64(record + 8));
      record = loadInt64(record);
    }
    return addresses;
  }

  /// How many frames of the program follow each other from [record] on. The
  /// first one of a thread that dartc starts names no other.
  static int _countAround(int record) {
    final table = functionNames();
    final start = namesBase() + loadInt32(table) + 1;
    final length = loadInt32(table + 4);
    var count = 0;
    while (record != 0) {
      final address = loadInt64(record + 8);
      if (!isIndex(address - start, length) && _placeInFeatures(address) < 0) {
        break;
      }
      count++;
      record = loadInt64(record);
    }
    return count;
  }

  /// How far into the space for features the call lies that returns to
  /// [address], or less than 0 if it is not there.
  static int _placeInFeatures(int address) {
    final space = featureSpace();
    if (space == 0) return -1;
    final place = address - space - 1, table = featureTable();
    return place < loadInt32(table + 4) << loadInt32(table) ? place : -1;
  }

  /// The table with the function whose call returns to [address], and the
  /// place of its name there. A function can end in a call.
  static (int, int) _nameBefore(int address) {
    var table = functionNames(), at = address - namesBase() - 1;
    if (_placeInFeatures(address) case final place when place >= 0) {
      at = place & (1 << loadInt32(featureTable())) - 1;
      final module = featureSpace() + place - at;
      table = module + loadInt32(module + 8);
    }
    at -= loadInt32(table);
    final before = table + 20, region = before + 4 * (at >> 16);
    final starts = before + 4 * (loadInt32(table + 4) >> 16) + 8;
    var low = loadInt32(region), high = loadInt32(region + 4);
    while (low < high) {
      final middle = (low + high) >> 1;
      if (loadUint16(starts + 2 * middle) <= at & 0xffff) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    final width = loadInt32(table + 8);
    final end = table + loadInt32(table + 12);
    final count = (end - starts) ~/ (2 + width);
    final own = starts + 2 * count + width * (low - 1);
    var place = 0;
    for (var i = width; i > 0; i--) {
      place = place << 8 | loadUint8(own + i - 1);
    }
    return (table, place);
  }

  /// The number at [place] and where the next one is.
  static (int, int) _number(int place) {
    var value = 0, shift = 0;
    while (true) {
      final byte = loadUint8(place++);
      value |= (byte & 127) << shift;
      if (byte < 128) return (value, place);
      shift += 7;
    }
  }

  String toString() {
    final text = StringBuffer();
    var count = 0;
    for (var at = 0; at < _addresses.length; at += 8) {
      final (table, name) = _nameBefore(_addresses.getInt64(at));
      if (name == 0) break;
      if (name == 1) continue;
      text.write('#${count++} ');
      _writeName(text, table, name);
      text.writeCharCode(0x0a);
    }
    return text.toString();
  }

  /// Writes the name at [place] of [table]. Each part is read in words, for
  /// which the table has room at its end.
  static void _writeName(StringBuffer text, int table, int place) {
    final parts = table + loadInt32(table + 16);
    var next = table + loadInt32(table + 12) + place - 2, at = text._length;
    while (true) {
      final (part, rest) = _number(next);
      final (length, from) = _number(parts + (part >> 1));
      for (var i = 0; i < length; i += 8) {
        final left = length - i;
        text._putWord(loadInt64(from + i), left < 8 ? left : 8, at + i);
      }
      at += length;
      if (part.isEven) break;
      at = text._putWord(0x2e, 1, at);
      next = rest;
    }
    text._length = at;
  }
}
