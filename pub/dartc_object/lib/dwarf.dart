/// What debuggers and other tools read of the calls of a program, in DWARF 5.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'bytes.dart';
import 'elf.dart';

/// A place in the source: the name of a function, and behind ` (` its file, a
/// line, and the place around it, if the function became part of that one's.
/// The last one is another that the same call stands for. Places count from one,
/// and zero is none. Line 0 is not known.
typedef SourcePlace = (String name, int line, int around, int other);

/// A file about code of [length] bytes. It tells the [names] of the functions at
/// [starts], of which some are empty, and the place of each of [calls],
/// by the byte before the address that the call returns to. Its number is in
/// [found]. All addresses are in order and count from the start of that code. No
/// other code has a place, as the lines of calls do not tell it. [section] with
/// its [bytes] is added.
///
/// An address has one place here. So its line is 0 if the call can also stand
/// for another line of the same function.
///
/// It is an object whose text is somewhere else, so the same file serves
/// wherever the code is.
Uint8List writeDebugFile(
  ElfMachine machine, {
  required int length,
  required List<int> starts,
  required List<String> names,
  required List<int> calls,
  required List<int> found,
  required List<SourcePlace> places,
  required String section,
  required Uint8List bytes,
}) {
  final writer = _Writer(length, starts, names, calls, found, places);
  final info = writer.info(), lines = writer.lines();
  return (ElfFile(machine)
        ..section('.text', 8, 6, ElfPart(64, 0, length))
        ..append('.debug_abbrev', 1, _abbreviations)
        ..append('.debug_info', 1, info)
        ..append('.debug_line', 1, lines)
        ..append(section, 1, bytes))
      .finish()
      .bytes;
}

extension on ByteWriter {
  void unsigned(int value) {
    for (; value > 127; value >>= 7) {
      u8(value & 127 | 128);
    }
    u8(value);
  }

  void signed(int value) {
    for (; value < -64 || value > 63; value >>= 7) {
      u8(value & 127 | 128);
    }
    u8(value & 127);
  }

  void name(String text) {
    bytes(utf8.encode(text));
    u8(0);
  }

  /// All that is written behind its length.
  Uint8List unit() {
    final bytes = finish();
    return (ByteWriter(.little)
          ..u32(bytes.length)
          ..bytes(bytes))
        .finish();
  }
}

const _unit = 1, _inlined = 2, _function = 3, _inline = 4;

/// What entries of each kind have: a tag, whether others are in them, and the
/// attributes with their forms.
final _abbreviations = Uint8List.fromList([
  // A compile unit: name, line program, start and length.
  ...[_unit, 0x11, 1, 0x03, 0x08, 0x10, 0x17, 0x11, 0x01, 0x12, 0x06, 0, 0],
  // A function that became part of others: name, and that it is inlined.
  ...[_inlined, 0x2e, 0, 0x03, 0x08, 0x20, 0x0b, 0, 0],
  // A function: name, start and length.
  ...[_function, 0x2e, 1, 0x03, 0x08, 0x11, 0x01, 0x12, 0x06, 0, 0],
  // One inside of another: which, start and length, and the place of the call.
  ...[_inline, 0x1d, 1, 0x31, 0x13, 0x11, 0x01, 0x12, 0x0b],
  ...[0x58, 0x0f, 0x59, 0x0f, 0, 0],
  0,
]);

final class _Writer(
  final int _length,
  final List<int> _starts,
  final List<String> _names,
  final List<int> _calls,
  final List<int> _found,
  final List<SourcePlace> _places,
) {
  /// The number of each file. The first stands for code without one.
  final _files = {'': 0};
  final _origins = <String, int>{};

  static String _nameOf(SourcePlace place) => place.$1.split(' (').first;

  int _fileOf(SourcePlace place) {
    final name = place.$1, at = name.indexOf(' (');
    final file = at < 0 ? '' : name.substring(at + 2);
    return _files.putIfAbsent(file, () => _files.length);
  }

  /// The place that is [depth] places around that with [number].
  SourcePlace _around(int number, int depth) {
    final place = _places[number - 1];
    return depth == 0 ? place : _around(place.$3, depth - 1);
  }

  /// The line of the place that is [depth] places around [inner], or zero if
  /// another place that the call stands for has a different line in the same
  /// function there.
  int _lineOf(int inner, int depth) {
    final place = _around(inner, depth);
    return _isUnsure(place, inner, depth) ? 0 : place.$2;
  }

  bool _isUnsure(SourcePlace place, int number, int depth) {
    while (number != 0) {
      final (name, line, around, other) = _places[number - 1];
      if (depth == 0
          ? name == place.$1 && line != place.$2
          : _isUnsure(place, around, depth - 1)) {
        return true;
      }
      number = other;
    }
    return false;
  }

  Uint8List info() {
    final out = ByteWriter(.little)
      ..u16(5)
      ..u8(1)
      ..u8(8)
      ..u32(0)
      ..u8(_unit)
      ..name('dartc')
      ..u32(0)
      ..u64(0)
      ..u32(_length);
    for (final place in _places) {
      final name = _nameOf(place);
      if (place.$3 == 0 || _origins.containsKey(name)) continue;
      // Offsets count from the length in front of the unit.
      _origins[name] = 4 + out.length;
      out
        ..u8(_inlined)
        ..name(name)
        ..u8(1);
    }
    var next = 0;
    for (final (i, start) in _starts.indexed) {
      final end = i + 1 < _starts.length ? _starts[i + 1] : _length;
      var name = _names[i];
      // A trace leaves the function out, but its calls tell what it is.
      if (name.isEmpty && next < _calls.length && _calls[next] < end) {
        var place = _places[_found[next] - 1];
        while (place.$3 != 0) {
          place = _places[place.$3 - 1];
        }
        name = _nameOf(place);
      }
      if (name.isEmpty) continue;
      out
        ..u8(_function)
        ..name(name)
        ..u64(start)
        ..u32(end - start);
      for (; next < _calls.length && _calls[next] < end; next++) {
        for (var depth = _inside(out, _calls[next], _found[next]); depth > 0;) {
          out.u8(0);
          depth--;
        }
      }
      out.u8(0);
    }
    return (out..u8(0)).unit();
  }

  /// Tells of the functions around [place] that it is in, from the outermost on
  /// and leaving out the first [depth], and how many they are.
  int _inside(ByteWriter out, int at, int place, [int depth = 0]) {
    final inner = _around(place, depth);
    if (inner.$3 == 0) return 0;
    final count = _inside(out, at, place, depth + 1) + 1;
    out
      ..u8(_inline)
      ..u32(_origins[_nameOf(inner)]!)
      ..u64(at)
      ..u8(1)
      ..unsigned(_fileOf(_places[inner.$3 - 1]))
      ..unsigned(_lineOf(place, depth + 1));
    return count;
  }

  /// Gives the one byte of each call its file and line, and the rest line 0.
  Uint8List lines() {
    final out = ByteWriter(.little)
      ..bytes([0, 9, 2])
      ..u64(0);
    // The first row has line 1 and the file with number 1.
    var at = 0, lastFile = 1, lastLine = 1;
    void row(int place, int file, int line) {
      if (place != at) {
        out
          ..u8(2)
          ..unsigned(place - at);
      }
      if (file != lastFile) {
        out
          ..u8(4)
          ..unsigned(file);
      }
      if (line != lastLine) {
        out
          ..u8(3)
          ..signed(line - lastLine);
      }
      out.u8(1);
      at = place;
      lastFile = file;
      lastLine = line;
    }

    row(0, 0, 0);
    for (final (i, call) in _calls.indexed) {
      final place = _places[_found[i] - 1];
      row(call, _fileOf(place), _lineOf(_found[i], 0));
      row(call + 1, lastFile, 0);
    }
    out
      ..u8(2)
      ..unsigned(_length - at)
      ..bytes([0, 1, 1]);
    return _withHeader(out.finish());
  }

  Uint8List _withHeader(Uint8List program) {
    final header = ByteWriter(.little)
      // Instructions of one byte, one in each row, all of them statements. No
      // operation stands for two steps, so the range of lines does not matter.
      ..bytes([1, 1, 1, 0, 1, 13])
      ..bytes([0, 1, 1, 1, 1, 0, 0, 0, 1, 0, 0, 1])
      // One directory, and the files: each has only a path.
      ..bytes([1, 1, 8, 1])
      ..name('.')
      ..bytes([1, 1, 8])
      ..unsigned(_files.length);
    _files.keys.forEach(header.name);
    return (ByteWriter(.little)
          ..u16(5)
          ..u8(8)
          ..u8(0)
          ..bytes(header.unit())
          ..bytes(program))
        .unit();
  }
}
