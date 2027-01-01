import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'api/options.dart';
import 'digest.dart';
import 'release.dart' as release;

/// Set for a dartc that is only asked for its version. The command of this
/// package starts another dartc, and must not be the one that it starts.
const askedVersion = 'DARTC_ASKED_VERSION';

/// Gives the path of the dartc that this package stands for: the one that
/// `DARTC` names, or that of the same version, which the install scripts have
/// installed or which an earlier call has downloaded, or else downloads it.
///
/// Throws a [ProcessException] that tells why there is none.
Future<String> findDartc({
  String version = release.version,
  Map<String, String> checksums = release.checksums,
  Map<String, String>? environment,
}) async {
  final variables = environment ?? Platform.environment;
  String? given(String name) => switch (variables[name]) {
    null || '' => null,
    final text => text,
  };
  if (given('DARTC') case final path?) {
    if (await _versionOf(path) == null) {
      throw _missing('DARTC names $path, which is no dartc that runs here.');
    }
    return path;
  }
  final target = hostTarget?.label;
  if (target == null) throw _missing('dartc does not run on this machine.');
  if (version == '') {
    throw _missing(
      'This copy of package:dartc is not from pub.dev and belongs to no '
      'release. Name the dartc to use in the environment variable DARTC.',
    );
  }
  final name = Platform.isWindows ? 'dartc.exe' : 'dartc';
  final home = given(Platform.isWindows ? 'USERPROFILE' : 'HOME');
  final root = given('DARTC_INSTALL') ?? (home == null ? null : '$home/.dartc');
  if (root != null) {
    final installed = '$root/bin/$name';
    if (File(installed).existsSync() &&
        await _versionOf(installed) == 'dartc $version') {
      return installed;
    }
  }
  final cache = _cacheOf(given);
  if (cache == null) {
    throw _missing('Name a directory in DARTC_CACHE, where dartc can be kept.');
  }
  // Only what has the right checksum gets there, and all at once.
  final kept = File('$cache/compilers/$version-$target/$name');
  if (!kept.existsSync()) {
    final sum = checksums[target];
    if (sum == null) throw _missing('dartc $version has none for $target.');
    final mirror =
        given('DARTC_MIRROR') ??
        'https://github.com/medz/dartc/releases/download';
    await _download(Uri.parse('$mirror/v$version/dartc-$target.gz'), sum, kept);
  }
  return kept.path;
}

ProcessException _missing(String why) => ProcessException('dartc', [], why);

/// The line in which the dartc at [path] tells its version, or null if there is
/// none that runs.
Future<String?> _versionOf(String path) async {
  try {
    final run = await Process.run(
      path,
      const ['--version'],
      environment: const {askedVersion: '1'},
    );
    final line = '${run.stdout}'.trim();
    return run.exitCode == 0 && line.startsWith('dartc ') ? line : null;
  } on ProcessException {
    return null;
  }
}

/// Where dartc itself keeps what belongs to no project, too.
String? _cacheOf(String? Function(String) given) {
  String? below(String variable, String path) => switch (given(variable)) {
    null => null,
    final directory => '$directory$path',
  };
  return given('DARTC_CACHE') ??
      (Platform.isWindows
          ? below('LOCALAPPDATA', r'\dartc')
          : Platform.isMacOS
          ? below('HOME', '/Library/Caches/dartc')
          : below('XDG_CACHE_HOME', '/dartc') ??
                below('HOME', '/.cache/dartc'));
}

/// Gets the program that [uri] has compressed, whose SHA-256 is [sum], and makes
/// it the file [output].
Future<void> _download(Uri uri, String sum, File output) async {
  stderr.writeln('Downloading $uri');
  final Uint8List packed;
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 30);
  try {
    // A server that sends nothing for as long as this has stopped.
    const patience = Duration(minutes: 1);
    final request = await client.getUrl(uri);
    final response = await request.close().timeout(patience);
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException('The server answered ${response.statusCode}.');
    }
    final bytes = BytesBuilder(copy: false);
    await response.timeout(patience).forEach(bytes.add);
    packed = bytes.takeBytes();
  } on Exception catch (error) {
    throw _missing('Cannot download $uri: $error');
  } finally {
    client.close(force: true);
  }
  final found = sha256(packed);
  if (found != sum) {
    throw _missing('$uri has the SHA-256 $found instead of $sum.');
  }
  // Several can do this at once, and each has a file of its own.
  final own = Random.secure().nextInt(1 << 32).toRadixString(16);
  final staged = File('${output.path}.$own');
  try {
    staged.parent.createSync(recursive: true);
    staged.writeAsBytesSync(gzip.decode(packed), flush: true);
    if (!Platform.isWindows) {
      final run = await Process.run('chmod', ['755', staged.path]);
      if (run.exitCode != 0) {
        throw FileSystemException('Cannot be made executable', staged.path);
      }
    }
    staged.renameSync(output.path);
  } on FileSystemException catch (error) {
    // Windows does not replace a program that runs, which is the same one.
    if (!output.existsSync()) throw _missing('Cannot keep dartc: $error');
  } finally {
    if (staged.existsSync()) staged.deleteSync();
  }
}
