import 'dart:io';

import 'package:dartc/compiler_api.dart';

import 'src/distribution/build.dart';
import 'src/embedded.dart';
import 'src/package.dart';

/// Builds the offline pub package and the native compiler for every host.
Future<void> main(List<String> arguments) async {
  if (arguments.isNotEmpty) {
    stderr.writeln('Usage: dart run tool/release.dart');
    exitCode = 64;
    return;
  }
  final command = await writeCommandEntry(),
      library = await writeLibraryEntry();
  final work = await command.parent.createTemp('release-');
  try {
    final assets = Directory.fromUri(work.uri.resolve('native/'));
    final downloads = Directory.fromUri(work.uri.resolve('standalone/'));
    await buildDistribution(library, command, work, assets, downloads);
    await packRelease(assets);
    await _install(assets, Directory('native'), work);
    await _install(downloads, Directory('build/standalone'), work);
    final executable = File('build/standalone/${hostTarget!.label}/dartc');
    await executable.copy('build/dartc');
  } finally {
    await work.delete(recursive: true);
  }
}

/// A failed build leaves the previous distribution available for development.
Future<void> _install(
  Directory staged,
  Directory output,
  Directory work,
) async {
  final old = await work.createTemp('previous-');
  final backup = Directory.fromUri(old.uri.resolve('distribution/'));
  if (await output.exists()) await output.rename(backup.path);
  try {
    await staged.rename(output.path);
  } catch (_) {
    if (await backup.exists()) await backup.rename(output.path);
    rethrow;
  }
}
