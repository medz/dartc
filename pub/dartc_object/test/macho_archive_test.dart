import 'dart:convert';
import 'dart:typed_data';

import 'package:dartc_object/macho_archive.dart';
import 'package:test/test.dart';

void main() {
  test('a sorted archive index points each symbol to its object member', () {
    final archive = writeArchive(Uint8List.fromList([1, 2, 3]), 'calls.o', [
      'second',
      'first',
    ]);
    expect(ascii.decode(archive.sublist(0, 8)), '!<arch>\n');
    final index = _member(archive, 8);
    expect(index.name, '__.SYMDEF SORTED');

    final data = ByteData.sublistView(index.contents);
    int word(int at) => data.getUint32(at, Endian.little);
    // Each index entry gives a string offset and then a member header offset.
    expect(word(0), 16);
    expect([word(4), word(12)], [0, 7]);
    expect([word(8), word(16)], [index.next, index.next]);
    expect(word(20), 16);
    expect(index.contents.sublist(24), [
      ...ascii.encode('_first\x00_second\x00'),
      0,
    ]);
    expect(_member(archive, index.next).name, 'calls.o');
  });

  test(
    'an empty index still leaves a complete binary member with a long name',
    () {
      const name = 'a_long_archive_member_name.o';
      final object = Uint8List.fromList([0, 0xfe, 0x20, 0xff, 0x55]);
      final archive = writeArchive(object, name, const []);
      final index = _member(archive, 8);
      expect(index.contents, Uint8List(8));
      final member = _member(archive, index.next);
      expect(member.name, name);
      expect(member.next, archive.length);
      expect(member.contents, [...object, 0, 0, 0]);
    },
  );
}

/// Finds the next member from the BSD archive header's recorded size.
({String name, Uint8List contents, int next}) _member(
  Uint8List archive,
  int at,
) {
  String field(int offset, int size) =>
      ascii.decode(archive.sublist(at + offset, at + offset + size));
  final extended = field(0, 16).trimRight();
  expect(extended, startsWith('#1/'));
  expect(field(58, 2), '`\n');
  final body = at + 60;
  final contents = body + int.parse(extended.substring(3));
  final next = body + int.parse(field(48, 10).trim());
  final name = ascii
      .decode(archive.sublist(body, contents))
      .split('\x00')
      .first;
  return (name: name, contents: archive.sublist(contents, next), next: next);
}
