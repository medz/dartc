import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Writes the files of the tar [archive] below [directory], which has none.
///
/// A package holds files and directories only: this refuses links, and names
/// that lead out of [directory].
/// [Format](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/pax.html#tag_20_94_13_06)
void unpackTar(Uint8List archive, String directory) {
  final made = <String>{directory}, programs = <String>[];
  String? longName;
  var at = 0;
  while (true) {
    if (at + 512 > archive.length) {
      throw const FormatException('The archive ends too early');
    }
    final header = Uint8List.sublistView(archive, at, at + 512);
    if (header[0] == 0 && header[124] == 0) break;
    _check(header);
    final size = _octal(header, 124, 12), start = at + 512;
    if (start + size > archive.length) {
      throw const FormatException('The archive ends too early');
    }
    at = start + (size + 511 & ~511);
    final content = Uint8List.sublistView(archive, start, start + size);
    switch (header[156]) {
      case 0x78: // x: what the next header has no room for
        longName = _pathOf(content) ?? longName;
        continue;
      case 0x4c: // L: the same of GNU tar
        longName = _text(content, 0, size);
        continue;
      case 0x67: // g: the same for all that follow
        if (_pathOf(content) == null) continue;
        throw const FormatException('The archive has one name for all files');
      case 0x35: // 5: a directory, made for its files
        break;
      case 0 || 0x30:
        final name = longName ?? _nameOf(header);
        final parts = [
          for (final part in name.split('/'))
            if (part != '.' && part != '') part,
        ];
        if (name.startsWith('/') ||
            parts.isEmpty ||
            parts.contains('..') ||
            Platform.isWindows && name.contains(RegExp(r'[\\:]'))) {
          throw FormatException('The archive has a file with the name "$name"');
        }
        final path = '$directory/${parts.join('/')}';
        final around = path.substring(0, path.lastIndexOf('/'));
        if (made.add(around)) Directory(around).createSync(recursive: true);
        File(path).writeAsBytesSync(content);
        // Whoever owns it can run it.
        if (_octal(header, 100, 8) & 0x40 != 0) programs.add(path);
      default:
        throw FormatException(
          'The archive has a link or a device: "${longName ?? _nameOf(header)}"',
        );
    }
    longName = null;
  }
  if (programs.isEmpty || Platform.isWindows) return;
  final result = Process.runSync('chmod', ['+x', ...programs]);
  if (result.exitCode != 0) {
    throw FileSystemException('${result.stderr}'.trim(), directory);
  }
}

void _check(Uint8List header) {
  var sum = 0;
  for (var i = 0; i < 512; i++) {
    sum += i >= 148 && i < 156 ? 0x20 : header[i];
  }
  if (sum != _octal(header, 148, 8)) {
    throw const FormatException('The archive has a damaged header');
  }
}

String _nameOf(Uint8List header) {
  final name = _text(header, 0, 100);
  if (header[257] != 0x75 || header[262] != 0) return name;
  final prefix = _text(header, 345, 155);
  return prefix.isEmpty ? name : '$prefix/$name';
}

String _text(Uint8List bytes, int start, int length) {
  var end = start;
  while (end < start + length && bytes[end] != 0) {
    end++;
  }
  return utf8.decode(Uint8List.sublistView(bytes, start, end));
}

int _octal(Uint8List bytes, int start, int length) {
  var value = 0;
  for (var i = start; i < start + length; i++) {
    final digit = bytes[i];
    if (digit == 0x20 || digit == 0) continue;
    if (digit < 0x30 || digit > 0x37) {
      throw const FormatException('The archive has a damaged header');
    }
    value = value * 8 + digit - 0x30;
  }
  return value;
}

/// The path among the lines `<length> <key>=<value>` of [records].
String? _pathOf(Uint8List records) {
  String? path;
  var at = 0;
  while (at < records.length) {
    final space = records.indexOf(0x20, at);
    final length = space < 0
        ? null
        : int.tryParse(_text(records, at, space - at));
    if (length == null ||
        length <= space - at ||
        at + length > records.length) {
      throw const FormatException('The archive has a damaged header');
    }
    final line = _text(records, space + 1, at + length - space - 2);
    if (line.startsWith('path=')) path = line.substring(5);
    if (line.startsWith('size=')) {
      throw const FormatException('The archive has a file with two sizes');
    }
    at += length;
  }
  return path;
}
