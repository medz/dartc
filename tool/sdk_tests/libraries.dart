/// Which tests a change of dartc can affect.
library;

import 'dart:io';

const root = 'pub/dartc_libraries/lib';

/// The packages that decide what a program means.
const front = [
  'pub/dartc_syntax/lib',
  'pub/dartc_analysis/lib',
  'pub/dartc_frontend/lib',
];

/// The tests of each library that the Dart SDK has tests of.
const _areas = {
  'async': 'lib/async',
  'collection': 'lib/collection',
  'convert': 'lib/convert',
  'core': 'corelib',
  'io': 'standalone',
  'isolate': 'lib/isolate',
  'math': 'lib/math',
  'typed_data': 'lib/typed_data',
};

/// The directories of the tests of what the files at [paths] below [root]
/// belong to: a library, or else all libraries that import them.
Set<String> affectedAreas(Iterable<String> paths) {
  final users = _users(), found = <String>{}, seen = <String>{};
  final pending = [for (final path in paths) _partOf(path)];
  while (pending.isNotEmpty) {
    final part = pending.removeLast();
    if (!seen.add(part)) continue;
    if (_areas[part] case final area?) {
      found.add(area);
    } else {
      pending.addAll(users[part] ?? const {});
    }
  }
  return found;
}

/// The directory or the file directly below [root] that holds [path].
String _partOf(String path) => path.split('/').first;

/// The parts that import each part.
Map<String, Set<String>> _users() {
  final users = <String, Set<String>>{};
  for (final file in Directory(root).listSync(recursive: true)) {
    if (file is! File || !file.path.endsWith('.dart')) continue;
    final user = _partOf(file.path.substring(root.length + 1));
    for (final match in _imports.allMatches(file.readAsStringSync())) {
      (users[match[1]!] ??= {}).add(user);
    }
  }
  return users;
}

final _imports = RegExp(
  "^(?:import|export) 'package:dartc_libraries/([^/']+)",
  multiLine: true,
);
