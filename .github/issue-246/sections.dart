import 'dart:io';
import 'dart:typed_data';

import 'observe.dart';

/// Read only the text section of a dartc or independent native control.
Uint8List codeSection(String path) {
  final headers = mac
      ? tool(['otool', '-l', path])
      : tool(['objdump', '-h', path]);
  final pattern = RegExp(
    mac
        ? r'sectname __text\s+segname __TEXT\s+addr \S+\s+size (\S+)\s+offset (\d+)'
        : r'^\s*\d+\s+\.text\s+(\S+)\s+\S+\s+\S+\s+(\S+)',
    multiLine: true,
  );
  final fields = pattern.allMatches(headers).single;
  final size = int.parse(fields[1]!, radix: mac ? null : 16);
  final offset = int.parse(fields[2]!, radix: mac ? 10 : 16);
  check(size > 0, path);
  return File(path).readAsBytesSync().sublist(offset, offset + size);
}
