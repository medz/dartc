/// Installs the pinned Lean that checks `formal/` into `.dart_tool/tools`,
/// which git ignores, and tells where it is. `formal/lean/lean-toolchain`
/// names the same version for editors.
///
/// Usage: `dart run tool/setup.dart`
library;

import 'dart:ffi';
import 'dart:io';

import 'package:crypto/crypto.dart';

const _version = '4.34.1';

/// The release archive for each host, and its SHA-256.
const _archives = {
  Abi.macosArm64: (
    name: 'darwin_aarch64',
    sha256: '65f22a4f047738ec742667b3247e836a86ebf06eabc12655c3dee00637e37866',
  ),
  Abi.linuxX64: (
    name: 'linux',
    sha256: '47bf4bbd78f70c2e9670598ab7124d92b6efb7330ff33e5fbb4030f6fd72e4e4',
  ),
  Abi.linuxArm64: (
    name: 'linux_aarch64',
    sha256: 'fdb974c2cdb4627e090d5d4007b913e09d13c4868720fb5594e22808b3de9e37',
  ),
};

final _tools = Directory('.dart_tool/tools').absolute;

/// The directory of the pinned `lean` and `lake`, installed once.
Future<String> lean() async {
  final home = Directory('${_tools.path}/lean-$_version');
  if (!home.existsSync()) {
    final archive = _archives[Abi.current()]!;
    final file = await _download(
      'https://github.com/leanprover/lean4/releases/download/v$_version/'
      'lean-$_version-${archive.name}.tar.zst',
      archive.sha256,
    );
    final unpacked = Directory('${home.path}.part');
    if (unpacked.existsSync()) unpacked.deleteSync(recursive: true);
    unpacked.createSync(recursive: true);
    final result = await Process.run('/bin/sh', [
      '-c',
      r'zstd -dc "$0" | tar -xf - -C "$1" --strip-components 1',
      file.path,
      unpacked.path,
    ]);
    if (result.exitCode != 0) {
      throw StateError('${file.path}: ${result.stderr}');
    }
    file.deleteSync();
    unpacked.renameSync(home.path);
  }
  return '${home.path}/bin';
}

Future<void> main() async => stdout.writeln(await lean());

/// The TLA+ model checker for the native thread protocol.
Future<String> tlc() async {
  const digest =
      '936a262061c914694dfd669a543be24573c45d5aa0ff20a8b96b23d01e050e88';
  final file = File('${_tools.path}/tla2tools.jar');
  if (!file.existsSync() ||
      '${await sha256.bind(file.openRead()).first}' != digest) {
    await _download(
      'https://github.com/tlaplus/tlaplus/releases/download/v1.7.4/tla2tools.jar',
      digest,
    );
  }
  return file.path;
}

/// Downloads [url] into the tools directory, and fails unless it has
/// [digest].
Future<File> _download(String url, String digest) async {
  _tools.createSync(recursive: true);
  stderr.writeln('Downloading $url');
  final client = HttpClient();
  try {
    final response = await (await client.getUrl(Uri.parse(url))).close();
    if (response.statusCode != HttpStatus.ok) {
      throw StateError('$url: HTTP ${response.statusCode}');
    }
    final file = File('${_tools.path}/${url.split('/').last}');
    await response.pipe(file.openWrite());
    if ('${await sha256.bind(file.openRead()).first}' != digest) {
      file.deleteSync();
      throw StateError('$url does not have the SHA-256 $digest.');
    }
    return file;
  } finally {
    client.close();
  }
}
