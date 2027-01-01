import 'dart:convert';
import 'dart:typed_data';

import '../bytes.dart';
import '../dartc_object.dart';

const _magic = '!<arch>\n', _headerBytes = 60, _longestName = 15;

/// An object file in a library, with the `symbols` that it defines.
typedef ArchiveMember = ({
  String name,
  Uint8List bytes,
  Iterable<String> symbols,
});

/// A library in the format that ELF and COFF share. [forWindows] adds the
/// sorted index of COFF and ends long names as it does.
Uint8List writeCommonArchive(
  List<ArchiveMember> members, {
  bool forWindows = false,
}) {
  final names = ByteWriter(.little);
  final labels = [
    for (final (:name, bytes: _, symbols: _) in members)
      _label(name, names, forWindows ? '\x00' : '/\n'),
  ];
  final symbols = [
    for (final (i, member) in members.indexed)
      for (final symbol in member.symbols) (name: symbol, member: i),
  ];
  final texts = _texts(symbols.map((s) => s.name));
  final sorted = [...symbols]..sort((a, b) => a.name.compareTo(b.name));
  var at = _magic.length + _memberBytes(4 + symbols.length * 4 + texts.length);
  if (forWindows) {
    at += _memberBytes(
      8 + members.length * 4 + symbols.length * 2 + texts.length,
    );
  }
  if (names.length != 0) at += _memberBytes(names.length);
  final starts = <int>[];
  for (final member in members) {
    starts.add(at);
    at += _memberBytes(member.bytes.length);
  }

  final out = ByteWriter(.little)..bytes(_magic.codeUnits);
  final index = ByteWriter(.big)..u32(symbols.length);
  for (final (name: _, :member) in symbols) {
    index.u32(starts[member]);
  }
  _writeMember(out, '/', (index..bytes(texts)).finish());
  if (forWindows) {
    final index = ByteWriter(.little)..u32(members.length);
    starts.forEach(index.u32);
    index.u32(symbols.length);
    for (final (name: _, :member) in sorted) {
      index.u16(member + 1);
    }
    index.bytes(_texts(sorted.map((s) => s.name)));
    _writeMember(out, '/', index.finish());
  }
  if (names.length != 0) _writeMember(out, '//', names.finish());
  for (final (i, member) in members.indexed) {
    _writeMember(out, labels[i], member.bytes);
  }
  return out.finish();
}

String _label(String name, ByteWriter names, String end) {
  final bytes = utf8.encode(name);
  if (bytes.length <= _longestName) return '$name/';
  final at = names.length;
  names
    ..bytes(bytes)
    ..bytes(end.codeUnits);
  return '/$at';
}

Uint8List _texts(Iterable<String> symbols) {
  final out = ByteWriter(.little);
  for (final symbol in symbols) {
    out
      ..bytes(utf8.encode(symbol))
      ..u8(0);
  }
  return out.finish();
}

int _memberBytes(int contents) => _headerBytes + contents + contents % 2;

void _writeMember(ByteWriter out, String name, Uint8List contents) {
  void field(String text, int width) => out.text(text.padRight(width), width);
  field(name, 16);
  field('0', 12);
  field('0', 6);
  field('0', 6);
  field('100644', 8);
  field('${contents.length}', 10);
  out
    ..text('`\n', 2)
    ..bytes(contents)
    ..zeros(contents.length % 2);
}

/// The objects in the file [name], which [bytes] are, by the names that they
/// define. It is one that [read] reads, or a library of them, each of which is
/// read once something needs it. [named] gives the name in C for a symbol.
Map<String, InputObject Function()> readObjects(
  Uint8List bytes,
  String name,
  InputObject Function(Uint8List bytes, String name) read,
  String Function(String symbol) named,
) {
  for (var i = 0; i < _magic.length; i++) {
    if (i < bytes.length && bytes[i] == _magic.codeUnitAt(i)) continue;
    final object = read(bytes, name);
    return {for (final symbol in object.symbols.keys) symbol: () => object};
  }
  return _LibraryReader(bytes, name, read, named).defining;
}

/// Finds what a library defines in its index.
final class _LibraryReader(
  final Uint8List _bytes,
  final String _name,
  final InputObject Function(Uint8List bytes, String name) _read,
  final String Function(String symbol) _named,
) {
  late final _data = ByteData.sublistView(_bytes);
  final defining = <String, InputObject Function()>{};
  final _opened = <int, InputObject>{};
  var _longNames = 0;

  this {
    // The index and the long names come before all other files.
    var index = 0;
    var at = _magic.length;
    for (; at + _headerBytes <= _bytes.length; at += _memberBytes(_size(at))) {
      final (:name, :start) = _member(at);
      if (name == '//') {
        _longNames = start;
      } else if (name == '/' || name.startsWith('__.SYMDEF')) {
        if (index != 0) continue;
        index = start;
        if (name == '/') {
          _readIndex(start);
        } else {
          _readSortedIndex(start, name.startsWith('__.SYMDEF_64') ? 8 : 4);
        }
      } else {
        break;
      }
    }
    if (index == 0 && at < _bytes.length) {
      throw ImageError('$_name has no index; run ranlib on it.');
    }
  }

  String _text(int at, int length) =>
      String.fromCharCodes(_bytes, at, at + length).trimRight();
  int _size(int at) => int.parse(_text(at + 48, 10));

  ({String name, int start}) _member(int at) {
    final text = _text(at, 16), start = at + _headerBytes;
    if (text.startsWith('#1/')) {
      // The name comes before the contents.
      final length = int.parse(text.substring(3));
      final name = _text(start, length);
      final end = name.indexOf('\x00');
      return (
        name: end < 0 ? name : name.substring(0, end),
        start: start + length,
      );
    }
    if (text.length > 1 && text.startsWith('/') && text != '//') {
      final from = _longNames + int.parse(text.substring(1));
      var end = from;
      while (_bytes[end] != 10 && _bytes[end] != 0) {
        end++;
      }
      return (name: _unmarked(_text(from, end - from)), start: start);
    }
    return (name: _unmarked(text), start: start);
  }

  /// A slash ends the name of a file, but for names of two bytes at most, which
  /// are those of the index and the long names.
  String _unmarked(String text) => text.length > 2 && text.endsWith('/')
      ? text.substring(0, text.length - 1)
      : text;

  void _define(int text, int at) {
    final symbol = utf8.decode(
      Uint8List.sublistView(_bytes, text, _bytes.indexOf(0, text)),
      allowMalformed: true,
    );
    defining.putIfAbsent(
      _named(symbol),
      () =>
          () => _opened[at] ??= _open(at),
    );
  }

  InputObject _open(int at) {
    final (:name, :start) = _member(at);
    final end = at + _headerBytes + _size(at);
    return _read(.sublistView(_bytes, start, end), '$name in $_name');
  }

  /// The index of ELF and COFF: where the file with each name is, and then
  /// the names.
  void _readIndex(int at) {
    final count = _data.getUint32(at);
    var text = at + 4 + count * 4;
    for (var i = 1; i <= count; i++) {
      _define(text, _data.getUint32(at + i * 4));
      text = _bytes.indexOf(0, text) + 1;
    }
  }

  /// The index of Mach-O: where each name and its file are, in numbers of
  /// [width] bytes.
  void _readSortedIndex(int at, int width) {
    int number(int at) => _data.getUint32(at, .little);
    final end = at + width + number(at), texts = end + width;
    for (var entry = at + width; entry < end; entry += width * 2) {
      _define(texts + number(entry), number(entry + width));
    }
  }
}
