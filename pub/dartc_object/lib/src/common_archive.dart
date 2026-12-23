import 'dart:convert';
import 'dart:typed_data';

import '../bytes.dart';

const _magic = '!<arch>\n', _headerBytes = 60, _longestName = 15;

/// An object file in a library, with the [symbols] that it defines.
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
