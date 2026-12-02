import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc/compiler_api.dart';

/// Writes an already-linked standalone, including its existing code signature.
Future<void> writeStandaloneFiles(
  Uint8List bytes, {
  required File executable,
  required File download,
}) async {
  final tar = _executableArchive(bytes);
  final compressed = switch (download.path) {
    final name when name.endsWith('.tar.gz') => Uint8List.fromList(
      GZipCodec(level: 9).encode(tar),
    ),
    final name when name.endsWith('.tar.xz') => await _xz(tar),
    _ => throw ArgumentError.value(
      download,
      'download',
      'Expected .tar.xz or .tar.gz.',
    ),
  };
  await executable.parent.create(recursive: true);
  await download.parent.create(recursive: true);
  writeOutput(bytes, executable.path, isExecutable: true);
  writeOutput(compressed, download.path, isExecutable: false);
}

Uint8List _executableArchive(Uint8List bytes) {
  const block = 512;
  final size = (bytes.length + block - 1) & -block;
  final tar = Uint8List(block + size + 2 * block);
  void field(int offset, String value) =>
      tar.setAll(offset, ascii.encode(value));
  void octal(int offset, int width, int value) =>
      field(offset, value.toRadixString(8).padLeft(width - 1, '0'));

  field(0, 'dartc');
  octal(100, 8, 0x1ed); // 0755
  octal(108, 8, 0);
  octal(116, 8, 0);
  octal(124, 12, bytes.length);
  octal(136, 12, 0);
  field(148, '        ');
  field(156, '0');
  field(
    257,
    'ustar\x00'
    '00',
  );
  final sum = tar.take(block).fold(0, (sum, b) => sum + b);
  field(148, '${sum.toRadixString(8).padLeft(6, '0')}\x00 ');
  tar.setAll(block, bytes);
  return tar;
}

Future<Uint8List> _xz(Uint8List tar) async {
  final process = await Process.start('xz', ['--threads=1', '-6', '--stdout']);
  final stdout = process.stdout.fold(
    BytesBuilder(copy: false),
    (out, chunk) => out..add(chunk),
  );
  final errors = process.stderr.transform(utf8.decoder).join();
  process.stdin.add(tar);
  await process.stdin.close();
  final (bytes, error, status) = await (stdout, errors, process.exitCode).wait;
  if (status != 0) throw ProcessException('xz', ['-6'], error.trim(), status);
  return bytes.takeBytes();
}
