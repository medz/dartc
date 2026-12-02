import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:yaml_edit/yaml_edit.dart';

import 'size.dart';

/// Makes the standalone package directory and the archive of the same files.
Future<void> packRelease(Directory native) async {
  await _writeNotices(native);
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

/// Includes the notices for the SDK and the compiler's transitive packages.
Future<void> _writeNotices(Directory native) async {
  final graph = jsonDecode(
    File('.dart_tool/package_graph.json').readAsStringSync(),
  );
  final dependencies = <String, List<String>>{
    for (final p in graph['packages'] as List)
      p['name'] as String: List<String>.from(p['dependencies'] as List),
  };
  final names = <String>{};
  void collect(String name) {
    if (name == 'dartc' || !names.add(name)) return;
    dependencies[name]!.forEach(collect);
  }

  collect('dartc_compiler');
  names.remove('dartc_compiler');
  final notices = StringBuffer('Dart SDK\n\n')
    ..writeln(File('src/sdk/std/LICENSE').readAsStringSync());
  for (final name in ['LICENSE-BoringSSL', 'LICENSE-GCC']) {
    notices.writeln(File('tool/boringssl/$name').readAsStringSync());
  }
  for (final name in names.toList()..sort()) {
    final lib = await Isolate.resolvePackageUri(Uri.parse('package:$name/'));
    final license = File.fromUri(lib!.resolve('../LICENSE'));
    notices
      ..writeln('\n$name\n')
      ..writeln(license.readAsStringSync());
  }
  File.fromUri(native.uri.resolve('NOTICES'))
      .writeAsStringSync(notices.toString());
}
