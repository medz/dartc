import 'dart:convert';
import 'dart:typed_data';

/// Puts the source and line of each call into the traces of a program, from the
/// file that was written with it. The layout is that of `_CallLines.table`.
final class Symbolizer._(final ByteData _table) {
  /// Reads [file], or throws [FormatException] if it has no calls.
  factory(Uint8List file) {
    final data = ByteData.sublistView(file);
    if (file.length > 64 && data.getUint32(0) == 0x7f454c46) {
      final sections = data.getUint64(40, .little);
      final last = data.getUint16(60, .little) - 1;
      (int, int) section(int i) => (
        data.getUint64(sections + 64 * i + 24, .little),
        data.getUint64(sections + 64 * i + 32, .little),
      );
      // The table of sections ends a file, so this has all of it.
      if (last > 0 && sections == file.length - 64 * (last + 1)) {
        // The writer puts the calls in front of the names of the sections.
        final (names, _) = section(last);
        final (start, size) = section(last - 1);
        final name =
            names + data.getUint32(sections + 64 * (last - 1), .little);
        if (name < sections && _textIn(file, name) == callsSection) {
          return Symbolizer._(ByteData.sublistView(file, start, start + size));
        }
      }
    }
    throw const FormatException('It has no lines of calls.');
  }

  /// The section with all places that a call can stand for.
  static const callsSection = '.dartc.calls';

  static final _call = RegExp(r'#(\d+) (.+) \(0x([0-9a-f]{1,8})\)\s*$');

  /// How many frames the trace has so far.
  var _count = 0;

  /// Whether a call was not one of this program.
  var missed = false;

  int _word(int at) => _table.getInt32(at, .little);
  int get _keys => _word(8);
  int _key(int i) => _word(16 + 4 * i);

  /// Where the frame is that belongs to the key [i].
  int _found(int i) => _frame(_word(16 + 4 * (_keys + i)));
  int _frame(int number) => number == 0 ? 0 : 8 * _keys + 16 * number;

  static String _textIn(Uint8List bytes, int at) =>
      utf8.decode(Uint8List.sublistView(bytes, at, bytes.indexOf(0, at)));

  String _name(int frame) =>
      _textIn(Uint8List.sublistView(_table), _word(frame));

  /// What to show for [line]. It is the same if that tells of no call, and more
  /// than one line if the call is in a function that became part of another.
  String resolve(String line) {
    final match = _call.firstMatch(line);
    if (match == null) return line;
    if (match[1] == '0') _count = 0;
    final start = line.substring(0, match.start), name = match[2]!;
    var frame = _callAt(int.parse(match[3]!, radix: 16), name);
    if (frame <= 0) {
      missed = missed || frame < 0;
      return '$start#${_count++} $name (0x${match[3]})';
    }
    final lines = StringBuffer();
    void add(String text) =>
        lines.write('${lines.isEmpty ? '' : '\n'}$start$text');
    for (; frame != 0; frame = _frame(_word(frame + 8))) {
      add('#${_count++} ${_placeOf(frame)}');
      var other = _frame(_word(frame + 12));
      for (var told = 1; other != 0; other = _frame(_word(other + 12))) {
        // The compiler keeps one more than this to show that there are others.
        if (++told > 3) {
          add('   or elsewhere');
          break;
        }
        add('   or ${_wayTo(other, _word(frame + 8))}');
      }
    }
    return '$lines';
  }

  /// The innermost frame of the call [at] this place in the function [name],
  /// zero if that has no line, or less if there is no such function here.
  int _callAt(int at, String name) {
    var low = 0, high = _keys;
    while (low < high) {
      final middle = low + high >> 1;
      _key(middle) < at ? low = middle + 1 : high = middle;
    }
    final hasLine = low < _keys && _key(low) == at;
    for (var i = hasLine ? low : low - 1; at < _word(4) && i >= 0; i--) {
      final frame = _found(i);
      // A function starts here.
      if (_word(frame + 4) == 0 && _word(frame + 8) == 0) {
        final found = _name(frame);
        if (!found.contains(' (')) {
          if (found != name) break;
          return hasLine ? _found(low) : 0;
        }
      }
    }
    return -1;
  }

  String _placeOf(int frame) {
    final name = _name(frame), line = _word(frame + 4);
    if (!name.contains(' (')) return name;
    return line > 0 ? '$name:$line)' : '$name)';
  }

  /// The place [frame] and those around it, up to the one with number [end].
  String _wayTo(int frame, int end) {
    final around = _word(frame + 8), place = _placeOf(frame);
    return around == 0 || around == end
        ? place
        : '$place in ${_wayTo(_frame(around), end)}';
  }
}
