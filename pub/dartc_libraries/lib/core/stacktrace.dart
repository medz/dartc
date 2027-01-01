part of 'core.dart';

/// Whether a trace also tells where each call is, for a file that has its line.
const _tellsPlaces = bool.fromEnvironment('dartc.addresses');

abstract interface class StackTrace {
  static const StackTrace empty = _StringStackTrace('');
  StackTrace();
  factory StackTrace.fromString(String stackTraceString) = _StringStackTrace;
  static StackTrace get current => _traceAt(frameRecord());
  String toString();
}

final class _StringStackTrace implements StackTrace {
  final String _text;

  const _StringStackTrace(this._text);

  String toString() => _text;
}

StackTrace _traceFrom(StackTrace? given, int record) =>
    given ?? _traceAt(record);

/// The trace of the throw that is on its way to a handler.
StackTrace? _onItsWay;
void _keepTrace(StackTrace? trace) => _onItsWay = trace;
StackTrace? _keptTrace() => _onItsWay;

/// The text of this trace for the report of an error that ends the program.
String _reportedTrace() {
  try {
    return '$_onItsWay\n';
  } catch (_) {
    return '';
  }
}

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

  String toString() {
    final text = StringBuffer();
    var count = 0;
    for (var at = 0; at < _addresses.length; at += 8) {
      final start = text._length;
      text.write('#$count ');
      final from = text._length;
      text._length = _writeName(text, _addresses.getInt64(at), from);
      final first = text._narrow[from];
      if (first > 0x0a) {
        count++;
        if (_tellsPlaces) {
          final start = namesBase() + loadInt32(functionNames());
          final place = _addresses.getInt64(at) - 1 - start;
          text
            .._length -= 1
            ..write(' (0x${place.toRadixString(16)})\n');
        }
      } else {
        text._length = start;
        if (first == 1) break;
      }
    }
    return text.toString();
  }

  /// Writes the name of the function whose call returns to [address] and the end
  /// of a line from [to] on, and tells where that ends. A function can end in a
  /// call.
  static int _writeName(StringBuffer text, int address, int to) {
    var table = functionNames(), at = address - namesBase() - 1;
    if (_placeInFeatures(address) case final place when place >= 0) {
      at = place & (1 << loadInt32(featureTable())) - 1;
      final module = featureSpace() + place - at;
      table = module + loadInt32(module + 8);
    }
    at -= loadInt32(table);
    var block = table + 20;
    final pairs = block + 8 * loadInt32(table + 12);
    while (block < pairs - 8 && loadInt32(block + 8) <= at) {
      block += 8;
    }
    at -= loadInt32(block);
    var next = loadInt32(block + 4), before = 0;
    while (true) {
      final word = _bitsAt(table, next), length = word & 15;
      next += length + 3;
      if (length == 0) break;
      final highest = 1 << length - 1;
      at -= word >> 4 & highest - 1 | highest;
      if (at >= 0) before++;
    }
    next++;
    final width = loadInt32(table + 8), ends = loadInt32(table + 16);
    while (true) {
      final code = _bitsAt(table, next) & (1 << width) - 1;
      next += width;
      if (before == 0) to = _put(text, code, to, pairs, width);
      if (code == 0x0a || code >= ends) {
        if (before-- == 0) return to;
      }
    }
  }

  static int _bitsAt(int place, int bit) =>
      loadInt64(place + (bit >> 3)) >> (bit & 7);

  /// Writes what [code] stands for from [at] on, and tells where that ends.
  static int _put(StringBuffer text, int code, int at, int pairs, int width) {
    while (code >= 128) {
      final both = _bitsAt(pairs, 2 * width * (code - 128));
      final mask = (1 << width) - 1;
      at = _put(text, both & mask, at, pairs, width);
      code = both >> width & mask;
    }
    return text._putWord(code, 1, at);
  }
}
