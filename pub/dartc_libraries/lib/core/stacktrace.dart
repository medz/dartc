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
      final (table, place) = _tableOf(_addresses.getInt64(at));
      // The frames of the functions that are part of this one come first.
      final frames = _framesAt(table, place);
      for (var i = frames.length - 1; i > 0; i--) {
        final (name, line) = frames[i];
        text.write('#$count ');
        text._length = _writeUnits(text, table, name, 0, text._length);
        _writeLine(text, line);
        count++;
      }
      final start = text._length;
      text.write('#$count ');
      final from = text._length;
      text._length = _writeName(text, table, place, from);
      final first = text._narrow[from];
      if (first > 0x0a) {
        _writeLine(text, frames.isEmpty ? 0 : frames[0].$2);
        count++;
      } else {
        text._length = start;
        if (first == 1) break;
      }
    }
    return text.toString();
  }

  /// Puts [line] in the parentheses that the name before the end of the line in
  /// [text] ends with, where it is known.
  static void _writeLine(StringBuffer text, int line) {
    if (line == 0) return;
    text._length -= 2;
    text.write(':$line)\n');
  }

  /// The table that names the function whose call returns to [address], and
  /// how far behind its first function the byte before the address lies. A
  /// function can end in a call.
  static (int, int) _tableOf(int address) {
    var table = functionNames(), at = address - namesBase() - 1;
    if (_placeInFeatures(address) case final place when place >= 0) {
      at = place & (1 << loadInt32(featureTable())) - 1;
      final module = featureSpace() + place - at;
      table = module + loadInt32(module + 8);
    }
    return (table, at - loadInt32(table));
  }

  /// The frames of the call with the key [place] from the outermost on, each
  /// with the bit at which its name starts and with its line, or none if the
  /// call has no line. The outermost one has no name of its own.
  static List<(int, int)> _framesAt(int table, int place) {
    final frames = <(int, int)>[];
    if (loadInt32(table + 20) == 0) return frames;
    final lines = table + loadInt32(table + 20);
    var low = 0, high = (loadInt32(lines) + 31) >> 5;
    while (high - low > 1) {
      final middle = low + high >> 1;
      if (loadInt32(lines + 4 + 8 * middle) <= place) {
        low = middle;
      } else {
        high = middle;
      }
    }
    var key = loadInt32(lines + 4 + 8 * low);
    var at = lines + loadInt32(lines + 8 + 8 * low);
    var left = loadInt32(lines) - 32 * low;
    if (left > 32) left = 32;
    frames.add((0, 0));
    for (; left > 0; left--) {
      final (step, afterStep) = _numberAt(at);
      key += step;
      if (key > place) break;
      var (head, next) = _numberAt(afterStep);
      var popped = 0, pushed = 0;
      if (head & 1 != 0) {
        (popped, next) = _numberAt(next);
        (pushed, next) = _numberAt(next);
      }
      while (popped-- > 0) {
        frames.removeLast();
      }
      final (name, line) = frames.last;
      frames.last = (name, line + (head >> 2 ^ -(head >> 1 & 1)));
      for (; pushed > 0; pushed--) {
        final (name, afterName) = _numberAt(next);
        final (line, after) = _numberAt(afterName);
        frames.add((name, line));
        next = after;
      }
      if (key == place) return frames;
      at = next;
    }
    return frames..clear();
  }

  /// The number in groups of seven bits at [at], and where it ends.
  static (int, int) _numberAt(int at) {
    var number = 0, shift = 0;
    while (true) {
      final byte = loadInt64(at++) & 0xff;
      number |= (byte & 0x7f) << shift;
      if (byte < 0x80) return (number, at);
      shift += 7;
    }
  }

  /// Writes the name of the function with the call at [at] in [table] and the
  /// end of a line from [to] on, and tells where that ends.
  static int _writeName(StringBuffer text, int table, int at, int to) {
    var block = table + 24;
    final end = block + 8 * loadInt32(table + 12);
    while (block < end - 8 && loadInt32(block + 8) <= at) {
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
    return _writeUnits(text, table, next + 1, before, to);
  }

  /// Writes the name that [before] others come before from [next] on, a bit of
  /// [table], from [to] on, and tells where that ends.
  static int _writeUnits(
    StringBuffer text,
    int table,
    int next,
    int before,
    int to,
  ) {
    final pairs = table + 24 + 8 * loadInt32(table + 12);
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
