import 'dart:convert';
import 'dart:io';

import 'package:yaml_edit/yaml_edit.dart';

import 'size.dart';

/// Makes the standalone package directory and the archive of the same files.
Future<void> packRelease(Directory native) async {
  final scratch = Directory('build').createTempSync('release-');
  try {
    final stage = Directory.fromUri(scratch.uri.resolve('package/'))
      ..createSync();
    final files = {'pubspec.yaml'};
    final packageFiles = [
      for (final name in ['README.md', 'CHANGELOG.md', 'LICENSE']) File(name),
      for (final name in ['lib', 'bin', 'hook'])
        ...Directory(name).listSync(recursive: true).whereType<File>(),
    ];
    final base = native.absolute.uri.toFilePath();
    final sources = {
      for (final file in packageFiles) file.path: file,
      for (final file in native.listSync(recursive: true).whereType<File>())
        'native/${file.absolute.path.substring(base.length)}': file,
    };
    for (final MapEntry(key: name, value: file) in sources.entries) {
      if (name.split('/').any((part) => part.startsWith('.'))) continue;
      files.add(name);
      final copy = File.fromUri(stage.uri.resolveUri(Uri.file(name)));
      copy.parent.createSync(recursive: true);
      file.copySync(copy.path);
    }
    final spec = YamlEditor(File('pubspec.yaml').readAsStringSync())
      ..remove(['publish_to'])
      ..remove(['workspace'])
      ..remove(['dev_dependencies']);
    File.fromUri(stage.uri.resolve('pubspec.yaml'))
        .writeAsStringSync(spec.toString());
    final name = 'dartc-${spec.parseAt(['version']).value}.tar.gz';
    final archive = File.fromUri(scratch.uri.resolve(name));
    await _run(Platform.resolvedExecutable, [
      'pub',
      '-C',
      stage.path,
      'publish',
      '--to-archive=${archive.absolute.path}',
      '--skip-validation',
    ]);
    final contents = const LineSplitter()
        .convert(await _run('tar', ['-tzf', archive.path]))
        .toSet();
    final missing = files.difference(contents);
    if (missing.isNotEmpty) {
      throw StateError('Missing from the pub archive: ${missing.join(', ')}.');
    }
    final published = Directory('build/package');
    if (published.existsSync()) {
      published.renameSync('${scratch.path}/previous');
    }
    stage.renameSync(published.path);
    reportBuilt(archive.renameSync('build/$name'));
  } finally {
    scratch.deleteSync(recursive: true);
  }
}

Future<String> _run(String executable, List<String> arguments) async {
  final result = await Process.run(executable, arguments);
  if (result.exitCode != 0) {
    throw ProcessException(
      executable,
      arguments,
      '${result.stdout}${result.stderr}',
      result.exitCode,
    );
  }
  return result.stdout as String;
}
