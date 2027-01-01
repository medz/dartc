/// Packages a release: the compiler in a reproducible archive, also in the one
/// format that a Dart program can read without more code, and a catalog of the
/// build IDs to match before symbolizing an address.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc_digest/dartc_digest.dart';

/// Writes [executable] as the release archive [output] with fixed metadata.
/// Beside it come the executable alone, compressed by gzip, and the catalog of
/// its build ID.
Future<void> writeRelease(File executable, File output) async {
  final target = executable.parent.path.split('/').last;
  final version = RegExp(
    r'^version: (\S+)$',
    multiLine: true,
  ).firstMatch(File('pub/dartc/pubspec.yaml').readAsStringSync())![1];
  await archive([executable], output);
  File(
    '${output.parent.path}/dartc-$target.gz',
  ).writeAsBytesSync(GZipCodec(level: 9).encode(executable.readAsBytesSync()));
  File('${output.parent.path}/dartc-$target.json').writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert({
      'release': version,
      'target': target,
      'symbols': 'embedded',
      'archive_sha256': _sha256(output),
      'artifacts': [_artifact(executable, target)],
    })}\n',
  );
}

/// Writes [files] without their directories to the USTAR archive [output],
/// compressed by xz. No time and no owner is in it, so the same files make the
/// same archive.
Future<void> archive(List<File> files, File output) async {
  final tar = BytesBuilder(copy: false);
  for (final file in files) {
    final bytes = file.readAsBytesSync();
    final name = file.uri.pathSegments.last;
    // On Windows, nothing else tells it.
    final runs = RegExp(r'^dartc(\.exe)?$|\.(so|dylib|dll)$').hasMatch(name);
    tar
      ..add(_header(name, bytes.length, runs ? 0x1ed : 0x1a4))
      ..add(bytes)
      ..add(Uint8List(-bytes.length & 511));
  }
  // Two zero blocks end the archive, padded to whole 10240-byte records.
  tar.add(Uint8List(1024 + -(tar.length + 1024) % 10240));
  final xz = await Process.start('xz', ['-9', '-T1', '-c']);
  final compressed = xz.stdout.fold(
    BytesBuilder(copy: false),
    (builder, chunk) => builder..add(chunk),
  );
  xz.stderr.drain<void>();
  xz.stdin.add(tar.takeBytes());
  await xz.stdin.close();
  if (await xz.exitCode != 0) throw StateError('xz failed for ${output.path}');
  output.writeAsBytesSync((await compressed).takeBytes());
}

/// The USTAR header of a file.
Uint8List _header(String name, int length, int mode) {
  final header = Uint8List(512);
  void field(int at, String text) => header.setAll(at, ascii.encode(text));
  String octal(int value, int width) =>
      '${value.toRadixString(8).padLeft(width - 1, '0')}\x00';
  field(0, name);
  field(100, octal(mode, 8));
  field(108, octal(0, 8));
  field(116, octal(0, 8));
  field(124, octal(length, 12));
  field(136, octal(0, 12));
  field(148, ' ' * 8);
  field(156, '0');
  field(257, 'ustar\x0000');
  final sum = header.fold(0, (sum, byte) => sum + byte);
  field(148, '${sum.toRadixString(8).padLeft(6, '0')}\x00 ');
  return header;
}

String _sha256(File file) => hexOf(sha256(file.readAsBytesSync()));

/// The target and platform build ID of [image], from its load command or its
/// named ELF note. Symbol stores know a PE image by its stamp and its size.
(String, String) _identity(Uint8List image) {
  final data = ByteData.sublistView(image);
  int u16(int at) => data.getUint16(at, Endian.little);
  int u32(int at) => data.getUint32(at, Endian.little);
  int u64(int at) => data.getUint64(at, Endian.little);
  String hex(int at) => [
    for (final byte in image.sublist(at, at + 16))
      byte.toRadixString(16).padLeft(2, '0'),
  ].join();
  if (u32(0) == 0xfeedfacf) {
    for (var at = 32, i = 0; i < u32(16); i++, at += u32(at + 4)) {
      if (u32(at) == 0x1b && u32(at + 4) == 24) {
        final cpu = u32(4) == 0x01000007 ? 'x64' : 'arm64';
        return ('macos_$cpu', hex(at + 8));
      }
    }
  } else if (u32(0) == 0x464c457f && image[4] == 2 && image[5] == 1) {
    final table = u64(40), stride = u16(58), count = u16(60);
    final names = u64(table + stride * u16(62) + 24);
    const wanted = '.note.gnu.build-id\x00';
    for (var i = 0; i < count; i++) {
      final at = table + stride * i;
      final name = names + u32(at);
      final named = image.sublist(name, name + wanted.length);
      if (u32(at + 4) != 7 || String.fromCharCodes(named) != wanted) continue;
      final note = u64(at + 24);
      if ((u32(note), u32(note + 4), u32(note + 8), u64(at + 32)) ==
              (4, 16, 3, 32) &&
          u32(note + 12) == 0x00554e47) {
        return (u16(18) == 62 ? 'linux_x64' : 'linux_arm64', hex(note + 16));
      }
    }
  } else if (u16(0) == 0x5a4d) {
    final header = u32(60);
    final cpu = u16(header + 4) == 0x8664 ? 'x64' : 'arm64';
    final stamp = u32(header + 8).toRadixString(16).padLeft(8, '0');
    return ('windows_$cpu', '$stamp${u32(header + 80).toRadixString(16)}');
  }
  throw StateError('missing dartc image build ID');
}

Map<String, String> _artifact(File file, String target) {
  final image = file.readAsBytesSync();
  final (actual, buildId) = _identity(image);
  if (actual != target) {
    throw StateError('${file.path}: expected $target, got $actual');
  }
  return {
    'file': file.uri.pathSegments.last,
    'build_id': buildId,
    'sha256': _sha256(file),
  };
}
