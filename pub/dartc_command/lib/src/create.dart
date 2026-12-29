import 'dart:io';

import 'package:dartc_packages/dartc_packages.dart';
import 'package:dartc_sources/dartc_sources.dart';

import 'options.dart';

/// Makes a project in the directory that [given] names, or in the current one,
/// and tells [output]. Files that are there stay as they are, and where there
/// are some with code, no example is added.
Future<void> createProject(Arguments given, StringSink output) async {
  if (given.sources.length > 1) {
    throw given.error('Only one directory can be given: ${given.sources[1]}');
  }
  final place = given.sources.firstOrNull ?? '.';
  // One that does not exist yet has no other name.
  final root = Directory(place).absolute.uri.normalizePath();
  final called = root.pathSegments.lastWhere((s) => s != '', orElse: () => '');
  final name = called.toLowerCase().replaceAll(RegExp('[^a-z0-9_]+'), '_');
  // The project needs the package `test`, which cannot be itself. The others
  // are no text in YAML.
  if (!name.startsWith(RegExp('[a-z]')) ||
      const ['test', 'true', 'false', 'null'].contains(name)) {
    throw UsageError(
      'A project cannot be called "$called". Name another directory, such as '
      'hello.',
    );
  }
  File at(String path) => File.fromUri(root.resolve(path));
  if (at('pubspec.yaml').existsSync()) {
    throw UsageError('There is a pubspec.yaml in $place already.');
  }
  final code = RegExp(r'^(?:bin|example|lib|test|tool|web|.*\.dart)$'),
      here = Directory.fromUri(root);
  final hasCode =
      here.existsSync() &&
      here.listSync().any(
        (it) => code.hasMatch(it.uri.pathSegments.lastWhere((s) => s != '')),
      );
  void write(String path, String text) {
    final file = at(path);
    if (file.existsSync()) return;
    file
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
  }

  write('pubspec.yaml', '''
name: $name
publish_to: none

environment:
  sdk: ^${StandardLibraries.language}.0
''');
  write('.gitignore', '.dart_tool/\nbuild/\n');
  output.writeln('Created $name${place == '.' ? '' : ' in $place'}.');
  if (hasCode) return;
  _writeExample(name, write);
  var isReady = true;
  try {
    await getPackages(
      root.toFilePath(),
      language: StandardLibraries.language,
      change: const Change(added: ['test'], isDev: true),
    );
  } on Exception catch (failure) {
    // The program runs without it.
    isReady = false;
    output.writeln('package:test is missing. $failure');
  }
  output.writeln();
  if (place != '.') {
    // A shell takes a space for the end of the name.
    output.writeln(place.contains(' ') ? '  cd "$place"' : '  cd $place');
  }
  if (!isReady) output.writeln('  dartc add -d test');
  output.writeln('  dartc run\n  dartc test');
}

/// Writes a program, a library and a test for the project [name].
void _writeExample(String name, void Function(String path, String text) write) {
  write('bin/$name.dart', '''
import 'package:$name/$name.dart';

void main(List<String> arguments) {
  print(greeting(arguments.isEmpty ? 'world' : arguments.first));
}
''');
  write('lib/$name.dart', r'''
String greeting(String name) => 'Hello, $name!';
''');
  // No line starts with an import of `test`, as if dartc needed it.
  write('test/${name}_test.dart', '''
import 'package:$name/$name.dart';\nimport 'package:test/test.dart';

void main() {
  test('greets by name', () {
    expect(greeting('Ada'), 'Hello, Ada!');
  });
}
''');
}
