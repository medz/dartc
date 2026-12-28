import 'dart:convert';
import 'dart:io';

import 'package:dartc_sources/src/archive.dart';
import 'package:test/test.dart';

/// What each package of a workspace needs.
const _dependencies = {
  'dartc_command': ['used'],
  'dartc_sources': <String>[],
  'used': ['far'],
  'far': <String>[],
  'other': ['used'],
};

/// The digest is a key of the cache: all that can change what the compiler
/// says has to change it.
void main() {
  test('follows the libraries and the packages of the compiler', () {
    final checkout = Directory.systemTemp.createTempSync('dartc-checker-');
    addTearDown(() => checkout.deleteSync(recursive: true));
    void write(String path, String text) {
      File('${checkout.path}/$path')
        ..createSync(recursive: true)
        ..writeAsStringSync(text);
    }

    write(
      '.dart_tool/package_config.json',
      jsonEncode({
        'packages': [
          for (final name in _dependencies.keys)
            {'name': name, 'rootUri': '../$name'},
        ],
      }),
    );
    write(
      '.dart_tool/package_graph.json',
      jsonEncode({
        'packages': [
          for (final MapEntry(key: name, value: needed)
              in _dependencies.entries)
            {'name': name, 'dependencies': needed},
        ],
      }),
    );
    var files = {'core.dart': utf8.encode('int a = 0;')};
    String digest() => checkerOf(files, checkout.uri);

    var last = digest();
    for (final name in ['dartc_command', 'dartc_sources', 'used', 'far']) {
      write('$name/lib/a.dart', 'int a = 0;');
      expect(digest(), isNot(last), reason: name);
      last = digest();
      write('$name/lib/a.dart', 'int a = 1;');
      expect(digest(), isNot(last), reason: name);
      last = digest();
    }
    write('other/lib/a.dart', 'int a = 0;');
    expect(digest(), last);
    files = {'core.dart': utf8.encode('int a = 1;')};
    expect(digest(), isNot(last));
  });

  test('covers every package that the sources of the compiler import', () {
    final checkout = Directory('pub').existsSync()
        ? Directory.current.uri
        : Directory.current.uri.resolve('../../');
    final used = compilerPackages(checkout);
    final imported = RegExp(
      r'''^(?:import|export) +['"]package:(\w+)/''',
      multiLine: true,
    );
    for (final name in used) {
      final lib = Directory.fromUri(checkout.resolve('pub/$name/lib/'));
      if (!lib.existsSync()) continue;
      for (final file in lib.listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.dart')) continue;
        for (final match in imported.allMatches(file.readAsStringSync())) {
          expect(used, contains(match[1]), reason: file.path);
        }
      }
    }
    expect(
      used,
      containsAll(['dartc_analysis', 'dartc_frontend', 'dartc_runtime']),
    );
    expect(used, isNot(anyOf(contains('analyzer'), contains('test'))));
  });
}
