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
/// around them ends it.
final class _CallTrace implements StackTrace {
  final List<int> _names;

  _CallTrace(int record) : _names = _around(record);

  static List<int> _around(int record) {
    final names = <int>[];
    while (true) {
      final name = _nameBefore(loadInt64(record + 8));
      if (name == 0) return names;
      if (name != 1) names.add(name);
      record = loadInt64(record);
    }
  }

  /// The address of the name of the function whose call returns to [address].
  /// A function can end in a call.
  static int _nameBefore(int address) {
    var table = functionNames(), at = address - namesBase() - 1;
    if (featureSpace() != 0) {
      final shift = loadInt32(featureTable());
      final place = address - featureSpace() - 1;
      if (place >= 0 && place < loadInt32(featureTable() + 4) << shift) {
        at = place & (1 << shift) - 1;
        final module = featureSpace() + place - at;
        table = module + loadInt32(module + 8);
      }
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
    var text = '';
    for (var i = 0; i < _names.length; i++) {
      text = '$text#$i ${_read(_names[i])}\n';
    }
    return text;
  }

  static String _read(int name) {
    final length = loadUint16(name), text = NarrowText(length);
    for (var i = 0; i < length; i++) {
      text[i] = loadUint8(name + 2 + i);
    }
    return text.finish();
  }
}
