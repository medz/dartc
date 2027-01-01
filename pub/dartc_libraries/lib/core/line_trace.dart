part of 'core.dart';

// A program whose traces only name functions has `no_lines.dart` instead.

StackTrace _traceAt(int record) => _LineTrace(record);

/// A [_CallTrace] that tells the source and line of each call, also of one in a
/// function that became part of its caller, and who waits for an `async` body.
/// Only a program whose traces tell lines has it, and there [functionNames]
/// gives the lines instead.
final class _LineTrace implements StackTrace {
  final Bytes _addresses;

  /// Where each body goes on that waits for the one that the calls are in, and
  /// the line at which it stopped, or null if the calls are in none that has
  /// waited itself.
  final List<int>? _waiting;

  _LineTrace(int record)
    : _addresses = _CallTrace._around(record),
      _waiting = waitingBodies?.call();

  String toString() {
    final text = StringBuffer();
    var count = 0;
    var resumed = false;
    calls:
    for (var at = 0; at < _addresses.length; at += 8) {
      final (table, place) = _tableOf(_addresses.getInt64(at) - 1);
      for (
        var frame = _frameAt(table, place);
        frame != 0;
        frame = _frame(table, loadInt32(frame + 8))
      ) {
        final line = loadInt32(frame + 4);
        // What is below made a body go on after a wait.
        if (line < 0) {
          resumed = true;
          break calls;
        }
        _write(text, count++, table, frame, line);
      }
    }
    if (_waiting case final waiting? when resumed) {
      text.write(_gap);
      for (var i = 0; i < waiting.length; i += 2) {
        final (table, place) = _tableOf(waiting[i]);
        final frame = _frameAt(table, place);
        if (frame != 0) _write(text, count++, table, frame, waiting[i + 1]);
        text.write(_gap);
      }
    }
    return text.toString();
  }

  static const _gap = '<asynchronous suspension>\n';

  /// The table for the code at [address], and how far that lies behind the
  /// first function there.
  static (int, int) _tableOf(int address) {
    var table = functionNames(), at = address - namesBase();
    if (_CallTrace._placeInFeatures(address + 1) case final place
        when place >= 0) {
      at = place & (1 << loadInt32(featureTable())) - 1;
      final module = featureSpace() + place - at;
      table = module + loadInt32(module + 8);
    }
    return (table, at - loadInt32(table));
  }

  /// The innermost frame of the call, or of the function, with the key [place],
  /// or zero if a trace leaves that out.
  static int _frameAt(int table, int place) {
    final keys = table + 16, count = loadInt32(table + 8);
    var low = 0, high = count;
    while (low < high) {
      final middle = low + high >> 1;
      loadInt32(keys + 4 * middle) < place ? low = middle + 1 : high = middle;
    }
    if (low == count || loadInt32(keys + 4 * low) != place) return 0;
    return _frame(table, loadInt32(keys + 4 * (count + low)));
  }

  /// The frame with [number], which counts from one, or zero for none.
  static int _frame(int table, int number) =>
      number == 0 ? 0 : table + 4 + 8 * loadInt32(table + 8) + 12 * number;

  static void _write(
    StringBuffer text,
    int count,
    int table,
    int frame,
    int line,
  ) {
    text.write('#$count ');
    var at = table + loadInt32(frame);
    for (var unit = loadUint8(at); unit != 0; unit = loadUint8(++at)) {
      text.writeCharCode(unit);
    }
    text.write(line == 0 ? ')\n' : ':$line)\n');
  }
}
