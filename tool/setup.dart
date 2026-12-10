/// Installs the pinned toolchains that check `formal/` into `.dart_tool/tools`,
/// which git ignores, and tells where they are.
///
/// Usage: `dart run tool/setup.dart`
library;

import 'dart:ffi';
import 'dart:io';

import 'package:crypto/crypto.dart';

/// A release archive and its SHA-256, for each host.
typedef _Archive = ({String url, String sha256});

/// A pinned tool, and where its release is for each host.
final class const _Tool(final String name, final Map<Abi, _Archive> archives);

const _lean = _Tool('lean-4.34.1', {
  Abi.macosArm64: (
    url: '$_leanReleases/lean-4.34.1-darwin_aarch64.tar.zst',
    sha256: '65f22a4f047738ec742667b3247e836a86ebf06eabc12655c3dee00637e37866',
  ),
  Abi.linuxX64: (
    url: '$_leanReleases/lean-4.34.1-linux.tar.zst',
    sha256: '47bf4bbd78f70c2e9670598ab7124d92b6efb7330ff33e5fbb4030f6fd72e4e4',
  ),
  Abi.linuxArm64: (
    url: '$_leanReleases/lean-4.34.1-linux_aarch64.tar.zst',
    sha256: 'fdb974c2cdb4627e090d5d4007b913e09d13c4868720fb5594e22808b3de9e37',
  ),
});
const _leanReleases =
    'https://github.com/leanprover/lean4/releases/download/v4.34.1';

const _java = _Tool('jre-21.0.13.1+2', {
  Abi.macosArm64: (
    url: '$_javaReleases/OpenJDK21U-jre_aarch64_mac_hotspot_21.0.13.1_2.tar.gz',
    sha256: '848feb1906c7de79de4f8391636042193fbd46eff86e26299506c4656f62c260',
  ),
  Abi.linuxX64: (
    url: '$_javaReleases/OpenJDK21U-jre_x64_linux_hotspot_21.0.13.1_2.tar.gz',
    sha256: '18f44fab9065217f3ba61d0eef8a7b5f3c3713aa7293001b0d4ac10ede3850f0',
  ),
  Abi.linuxArm64: (
    url:
        '$_javaReleases/OpenJDK21U-jre_aarch64_linux_hotspot_21.0.13.1_2.tar.gz',
    sha256: '52bc58323d9266538a6361a3cf8365fc1186dd9510d7f33f623681c4aabb7e72',
  ),
});
const _javaReleases =
    'https://github.com/adoptium/temurin21-binaries/releases/download/jdk-21.0.13.1%2B2';

const _tla = (
  name: 'tla2tools-1.8.0.jar',
  url: 'https://github.com/tlaplus/tlaplus/releases/download/v1.8.0/tla2tools.jar',
  sha256: '28db9aefb82351b746c3d87cfab58a9c82ae704ebcc9ee7544b79e68462d6f1b',
);

final _tools = Directory('.dart_tool/tools').absolute;

/// The directory of the pinned `lean` and `lake`.
Future<String> lean() async => '${await _install(_lean)}/bin';

/// The command that runs TLC: the pinned Java with the pinned TLA+ tools.
Future<List<String>> tlc() async => [
  '${await _install(_java)}/'
      '${Abi.current() == Abi.macosArm64 ? 'Contents/Home/' : ''}bin/java',
  '-XX:+UseParallelGC',
  '-cp',
  await _download(_tla.url, _tla.sha256, _tla.name),
  'tlc2.TLC',
];

Future<void> main() async {
  stdout
    ..writeln('lean: ${await lean()}')
    ..writeln('tlc: ${(await tlc()).join(' ')}');
}

/// Installs [tool] once and gives the directory its archive holds.
Future<String> _install(_Tool tool) async {
  final home = Directory('${_tools.path}/${tool.name}');
  if (home.existsSync()) return home.path;
  final archive = tool.archives[Abi.current()]!;
  final file = await _download(archive.url, archive.sha256, '${tool.name}.tar');
  final unpacked = Directory('${home.path}.part');
  if (unpacked.existsSync()) unpacked.deleteSync(recursive: true);
  unpacked.createSync(recursive: true);
  final decompress = archive.url.endsWith('.zst') ? 'zstd -dc' : 'gzip -dc';
  await _run('/bin/sh', [
    '-c',
    '$decompress "\$0" | tar -xf - -C "\$1" --strip-components 1',
    file,
    unpacked.path,
  ]);
  File(file).deleteSync();
  unpacked.renameSync(home.path);
  return home.path;
}

/// Downloads [url] once as [name], and fails unless it has [digest].
Future<String> _download(String url, String digest, String name) async {
  final file = File('${_tools.path}/$name');
  if (file.existsSync()) return file.path;
  _tools.createSync(recursive: true);
  stderr.writeln('Downloading $url');
  final client = HttpClient();
  try {
    final response = await (await client.getUrl(Uri.parse(url))).close();
    if (response.statusCode != HttpStatus.ok) {
      throw StateError('$url: HTTP ${response.statusCode}');
    }
    final part = File('${file.path}.part');
    await response.pipe(part.openWrite());
    if ('${await sha256.bind(part.openRead()).first}' != digest) {
      part.deleteSync();
      throw StateError('$url does not have the SHA-256 $digest.');
    }
    part.renameSync(file.path);
    return file.path;
  } finally {
    client.close();
  }
}

Future<void> _run(String executable, List<String> arguments) async {
  final result = await Process.run(executable, arguments);
  if (result.exitCode != 0) {
    throw StateError('$executable $arguments:\n${result.stderr}');
  }
}
