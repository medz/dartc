/// What debuggers and other tools read of the calls of a program, in DWARF 5.
library;

import 'dart:convert';
import 'dart:typed_data';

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

final class _Bytes() {
  final _bytes = BytesBuilder(copy: false);

  int get length => _bytes.length;

  void u8(int value) => _bytes.addByte(value);

  void number(int value, int bytes) {
    for (var i = 0; i < bytes; i++) {
      u8(value >> 8 * i & 0xff);
    }
  }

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

  void text(String text) => this
    ..add(utf8.encode(text))
    ..u8(0);

  void add(Uint8List bytes) => _bytes.add(bytes);

  Uint8List take() => _bytes.takeBytes();

  /// All of them behind their length.
  Uint8List unit() {
    final bytes = take();
    number(bytes.length, 4);
    add(bytes);
    return take();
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
  final _files = <String, int>{};
  final _origins = <String, int>{};

  static String _nameOf(SourcePlace place) => place.$1.split(' (').first;

  int _fileOf(SourcePlace place) {
    final name = place.$1, at = name.indexOf(' (');
    final file = at < 0 ? '' : name.substring(at + 2);
    return _files.putIfAbsent(file, () => _files.length);
  }

  int _lineOf(SourcePlace place) {
    final (name, line, _, first) = place;
    for (var other = first; other != 0; other = _places[other - 1].$4) {
      if (_places[other - 1].$1 == name) return 0;
    }
    return line;
  }

  Uint8List info() {
    final out = _Bytes()
      ..number(5, 2)
      ..u8(1)
      ..u8(8)
      ..number(0, 4)
      ..u8(_unit)
      ..text('dartc')
      ..number(0, 4)
      ..number(0, 8)
      ..number(_length, 4);
    for (final place in _places) {
      final name = _nameOf(place);
      if (place.$3 == 0 || _origins.containsKey(name)) continue;
      // Offsets count from the length in front of the unit.
      _origins[name] = 4 + out.length;
      out
        ..u8(_inlined)
        ..text(name)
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
        ..text(name)
        ..number(start, 8)
        ..number(end - start, 4);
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

  /// Tells of all functions around [place] that it is in, from the outermost on,
  /// and how many they are.
  int _inside(_Bytes out, int at, int place) {
    final inner = _places[place - 1];
    if (inner.$3 == 0) return 0;
    final depth = _inside(out, at, inner.$3) + 1, call = _places[inner.$3 - 1];
    out
      ..u8(_inline)
      ..number(_origins[_nameOf(inner)]!, 4)
      ..number(at, 8)
      ..u8(1)
      ..unsigned(_fileOf(call))
      ..unsigned(_lineOf(call));
    return depth;
  }

  /// Gives the one byte of each call its file and line, and the rest line 0.
  Uint8List lines() {
    final out = _Bytes()
      ..add(Uint8List.fromList([0, 9, 2]))
      ..number(0, 8);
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

    row(0, 1, 0);
    for (final (i, call) in _calls.indexed) {
      final place = _places[_found[i] - 1];
      row(call, _fileOf(place), _lineOf(place));
      row(call + 1, lastFile, 0);
    }
    out
      ..u8(2)
      ..unsigned(_length - at)
      ..add(Uint8List.fromList([0, 1, 1]));
    return _withHeader(out.take());
  }

  Uint8List _withHeader(Uint8List program) {
    final header = _Bytes()
      // Instructions of one byte, one in each row, all of them statements. No
      // operation stands for two steps, so the range of lines does not matter.
      ..add(Uint8List.fromList([1, 1, 1, 0, 1, 13]))
      ..add(Uint8List.fromList([0, 1, 1, 1, 1, 0, 0, 0, 1, 0, 0, 1]))
      // One directory, and the files: each has only a path.
      ..add(Uint8List.fromList([1, 1, 8, 1]))
      ..text('.')
      ..add(Uint8List.fromList([1, 1, 8]))
      ..unsigned(_files.length);
    _files.keys.forEach(header.text);
    return (_Bytes()
          ..number(5, 2)
          ..u8(8)
          ..u8(0)
          ..add(header.unit())
          ..add(program))
        .unit();
  }
}
