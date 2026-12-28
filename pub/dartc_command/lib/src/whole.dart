import 'dart:convert' show jsonEncode, utf8;
import 'dart:io';

import 'package:dartc/compiler_api.dart' show writeOutput;
import 'package:dartc_packages/yaml.dart';
import 'package:dartc_sources/dartc_sources.dart';
import 'package:dartc_syntax/dartc_syntax.dart';

/// Writes a library that imports all of the package in [root], and of the
/// packages below it that belong to the same workspace, and gives its path.
/// Hidden directories, their `build/` and other packages are left out.
String wholeOf(String root) {
  final source = File('$root/.dart_tool/dartc/check.dart');
  final packages = Packages.around(source.path);
  final text = StringBuffer();
  void visit(Directory directory) {
    final all = directory.listSync(followLinks: false)
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final entity in all) {
      final uri = entity.uri, path = entity.path;
      final name = path.substring(directory.path.length + 1);
      if (name.startsWith('.')) continue;
      if (entity is File && name.endsWith('.dart')) {
        if (_isPart(entity)) continue;
        final package = packages.of(uri);
        final libraries = '${package?.libraries}';
        // One that others import by its package is not another library.
        final target = '$uri'.startsWith(libraries)
            ? 'package:${package!.name}/${'$uri'.substring(libraries.length)}'
            : '$uri';
        text.writeln('import ${jsonEncode(target).replaceAll(r'$', r'\$')};');
      } else if (entity is Directory) {
        final pubspec = File('$path/pubspec.yaml');
        final isLeftOut = pubspec.existsSync()
            ? packages.of(uri)?.root != uri ||
                  valueInYaml(pubspec.readAsStringSync(), 'resolution') !=
                      'workspace'
            : name == 'build' &&
                  File('${directory.path}/pubspec.yaml').existsSync();
        if (!isLeftOut) visit(entity);
      }
    }
  }

  visit(Directory(root));
  // Another dartc can read it now.
  writeOutput(utf8.encode('$text'), source.path, isExecutable: false);
  return source.path;
}

/// Whether [file] is a part of a library, with which it is checked.
bool _isPart(File file) {
  final tree = Tree();
  final Node unit;
  try {
    unit = Parser(Names())
        .parse(tree, file.readAsBytesSync(), skipsBodies: true);
  } on SyntaxFailure {
    // The compiler tells where.
    return false;
  }
  final directives = tree.leftPlace(unit);
  for (var i = 0; i < tree.count(directives); i++) {
    if (tree.kind(tree.itemNode(directives, i)) == .partOf) return true;
  }
  return false;
}
