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
///
/// In an `async` body that has waited, the calls have what made it go on below
/// the body. After them a zero word tells of the wait, and then for each body
/// that waits for the one before come where it goes on, the line at which it
/// stopped and another zero word.
final class _CallTrace implements StackTrace {
  final Bytes _addresses;

  _CallTrace(int record) : _addresses = _around(record);

  static Bytes _around(int record) {
    final waiting = resumedBody?.callers();
    final table = functionNames();
    final start = namesBase() + loadInt32(table) + 1;
    final length = loadInt32(table + 4);
    // The first frame of a thread that dartc starts names no other.
    var count = 0, last = record;
    while (last != 0) {
      final address = loadInt64(last + 8);
      if (!isIndex(address - start, length) && _placeInFeatures(address) < 0) {
        break;
      }
      count++;
      last = loadInt64(last);
    }
    final words = waiting == null ? 0 : 1 + 3 * (waiting.length >> 1);
    final addresses = Bytes.unset(8 * (count + words));
    for (var at = 0; at < 8 * count; at += 8) {
      addresses.set64(at, loadInt64(record + 8));
      record = loadInt64(record);
    }
    if (waiting == null) return addresses;
    var at = 8 * count;
    addresses.set64(at, 0);
    for (var i = 0; i < waiting.length; i += 2) {
      addresses
        ..set64(at += 8, waiting[i])
        ..set64(at += 8, waiting[i + 1])
        ..set64(at += 8, 0);
    }
    return addresses;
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
    var waits = false;
    calls:
    for (var at = 0; at < _addresses.length; at += 8) {
      final address = _addresses.getInt64(at);
      if (address == 0) {
        text.write('<asynchronous suspension>\n');
        waits = true;
        continue;
      }
      final (table, place) = _tableOf(address);
      // The frames of the functions that are part of this one come first. A
      // body that waits has its line beside it.
      final frames = waits ? const <(int, int)>[] : _framesAt(table, place);
      final waited = waits ? _addresses.getInt64(at += 8) : 0;
      // The last is the function itself, whose name goes by the place.
      for (var i = frames.isEmpty ? 0 : frames.length - 1; i >= 0; i--) {
        final line = frames.isEmpty ? waited : frames[i].$2;
        final start = text._length;
        text.write('#$count ');
        final from = text._length;
        text._length = i == 0
            ? _writeName(text, table, place, from)
            : _writeUnits(text, table, frames[i].$1, 0, from);
        final first = text._narrow[from];
        // A line below zero is that of a function which only hands on.
        if (first > 0x0a && line >= 0) {
          _writeLine(text, line);
          count++;
          continue;
        }
        text._length = start;
        if (first == 1) break calls;
        if (first == 2) {
          // What is below made a body go on after a wait.
          while (at < _addresses.length && _addresses.getInt64(at) != 0) {
            at += 8;
          }
          at -= 8;
          continue calls;
        }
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
      if (loadInt32(lines + 8 + 8 * middle) <= place) {
        low = middle;
      } else {
        high = middle;
      }
    }
    var key = loadInt32(lines + 8 + 8 * low);
    var at = loadInt32(lines + 12 + 8 * low);
    final names = loadInt32(lines + 4), width = loadInt32(table + 8);
    var left = loadInt32(lines) - 32 * low;
    if (left > 32) left = 32;
    frames.add((0, 0));
    for (; left > 0; left--) {
      final (step, afterStep) = _numberAt(lines, at, 5);
      key += step;
      if (key > place) break;
      var (head, next) = _numberAt(lines, afterStep, 1);
      var popped = 0, pushed = 0;
      if (head & 1 != 0) {
        (popped, next) = _numberAt(lines, next, 1);
        (pushed, next) = _numberAt(lines, next, 1);
      }
      while (popped-- > 0) {
        frames.removeLast();
      }
      final (name, line) = frames.last;
      frames.last = (name, line + (head >> 2 ^ -(head >> 1 & 1)));
      for (; pushed > 0; pushed--) {
        final (name, afterName) = _numberAt(lines, next, 11);
        final (line, after) = _numberAt(lines, afterName, 6);
        frames.add((names + name * width, line));
        next = after;
      }
      if (key == place) return frames;
      at = next;
    }
    return frames..clear();
  }

  /// The number at [bit] from [place] on, which has its [low] lowest bits as
  /// they are behind the Elias gamma code of the rest plus one, and the bit
  /// behind it.
  static (int, int) _numberAt(int place, int bit, int low) {
    // A load has 57 bits or more, enough for any number that has up to 22 bits
    // above its lowest ones.
    var word = _bitsAt(place, bit), length = 0;
    while (word & 1 == 0) {
      word >>= 1;
      length++;
    }
    final high = 1 << length | word >> 1 & (1 << length) - 1;
    final number = high - 1 << low | word >> length + 1 & (1 << low) - 1;
    return (number, bit + 2 * length + 1 + low);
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
