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
    final table = functionNames(), last = 8 * loadInt32(table) - 4;
    final start = namesBase() + loadInt32(table + 4);
    final length = namesBase() + loadInt32(table + last) - start;
    var count = 0;
    while (record != 0) {
      final address = loadInt64(record + 8), at = address - start;
      if ((at <= 0 || at > length) && _placeInFeatures(address) < 0) break;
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

  /// The address of the name of the function whose call returns to [address].
  /// A function can end in a call.
  static int _nameBefore(int address) {
    var table = functionNames(), at = address - namesBase() - 1;
    if (_placeInFeatures(address) case final place when place >= 0) {
      at = place & (1 << loadInt32(featureTable())) - 1;
      final module = featureSpace() + place - at;
      table = module + loadInt32(module + 8);
    }
    var low = 0, high = loadInt32(table);
    while (low < high) {
      final middle = (low + high) >> 1;
      if (loadInt32(table + 4 + 8 * middle) <= at) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    final name = low == 0 ? 0 : loadInt32(table + 8 * low);
    return name <= 1 ? name : table + name;
  }

  String toString() {
    final text = StringBuffer();
    var count = 0;
    for (var at = 0; at < _addresses.length; at += 8) {
      final name = _nameBefore(_addresses.getInt64(at));
      if (name == 0) break;
      if (name != 1) text.writeln('#${count++} ${_read(name)}');
    }
    return text.toString();
  }

  static String _read(int name) {
    final length = loadUint16(name), text = NarrowText(length);
    for (var i = 0; i < length; i++) {
      text[i] = loadUint8(name + 2 + i);
    }
    return text.finish();
  }
}
