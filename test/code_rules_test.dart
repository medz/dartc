import 'dart:io';

import 'package:test/test.dart';

import 'support/citations.dart';
import 'support/dependencies.dart';
import 'support/library_names.dart';
import 'support/number_records.dart';
import 'support/syntax.dart';

/// The files of this repository matching [patterns].
List<String> _sources([List<String> patterns = const ['*.dart']]) {
  final listed = Process.runSync('git', [
    'ls-files',
    '--cached',
    '--others',
    '--exclude-standard',
    ...patterns,
  ]).stdout;
  return [
    for (final path in (listed as String).split('\n'))
      if (path.isNotEmpty && File(path).existsSync()) path,
  ];
}

/// Whether [path] is a program that tests compile, whose comments the
/// formatter would move away from their statements.
bool _isProgram(String path) => path.startsWith('test/programs/');

/// The files that an entry in the options of the analyzer leaves out.
final _excluded = RegExp(r'^ +- (\S*[*/.]\S*)$', multiLine: true);

void main() {
  test('compiler dependencies follow the package and phase boundaries', () {
    expect(dependencyViolations(_sources()), isEmpty);
  });

  test('the compiler collects numbers with names as objects of a class', () {
    final sources = _sources(['pub/*.dart']).where(
      (path) =>
          path.split('/')[2] == 'lib' &&
          !path.startsWith('pub/dartc_libraries'),
    );
    expect(collectedNumberRecords(sources), isEmpty);
  });

  test('the compiler treats all packages of programs alike', () {
    final sources = _sources(['pub/dartc*.dart']);
    expect(
      namedPackages(
        sources.where(
          (path) =>
              path.split('/')[2] == 'lib' &&
              // `dartc test` writes a program that uses package:test, and
              // compiles it like all others.
              path != 'pub/dartc_command/lib/src/tests.dart',
        ),
      ),
      isEmpty,
    );
  });

  for (final (name, first, path) in [
    ('ffi', '/// Exports', 'interop/annotation'),
    ('memory', '/// The address', 'memory/address'),
    ('thread', '/// How threads', 'thread/waiting'),
  ]) {
    test('dartc:$name and package:dartc/$name.dart declare the same', () {
      // Everything but the comments and imports at the start of the file.
      String declared(String path) {
        final text = File(path).readAsStringSync();
        return text.substring(text.indexOf(first));
      }

      expect(
        declared('pub/dartc_libraries/lib/dartc/$name.dart'),
        declared('pub/dartc/lib/src/$path.dart'),
      );
    });
  }

  test('the front end names what only one library declares', () {
    expect(
      ambiguousNames(
        _sources(['pub/dartc_libraries/lib/*.dart']),
        _sources(['pub/dartc_frontend/lib/*.dart']),
      ),
      isEmpty,
    );
  });

  test('the analyzer covers every Dart source in pub/', () {
    // Our dart:core is only valid as that, so its interface test checks it.
    // Its parts run on the Dart VM in a library of their own.
    expect(
      [
        for (final path in _sources(['pub/*analysis_options.yaml']))
          for (final entry in _excluded.allMatches(
            File(path).readAsStringSync(),
          ))
            '$path: ${entry[1]}',
      ],
      // The parts of dart:core that the Dart VM can load, and their tests.
      [
        for (final path in [
          'lib/core/**',
          // No library has it for the analyzer, but most programs do.
          'lib/async/no_callers.dart',
          'test/support/core.dart',
          'test/vm/core/**',
        ])
          'pub/dartc_libraries/analysis_options.yaml: $path',
      ],
    );
  });

  test('the analyzer has nothing to report', () {
    final result = Process.runSync(Platform.resolvedExecutable, [
      'analyze',
      '--fatal-infos',
    ]);
    expect(result.exitCode, 0, reason: result.stdout as String);
  });

  test('citations name pinned language lines and explain divergences', () {
    final citations = Citations.pinned();
    final found = [
      for (final path in _sources(['*.dart', '*.md']))
        ...citations.check(
          File(path).readAsStringSync(),
          path,
          isProgram: _isProgram(path),
        ),
    ];
    expect(found, isEmpty);
  });

  test('tests, tools and CI are written in Dart', () {
    // C stays where tests call compiled Dart from C.
    // install.sh runs before there is a Dart SDK or a dartc.
    final scripts = _sources(['*.py', '*.sh', '*.jq', '*.js', '*.rb', '*.pl']);
    expect(scripts.where((path) => path != 'install.sh'), isEmpty);
  });

  test('files have at most 600 lines and functions at most 80', () {
    final found = <String>[];
    void check(String what, int lines, int limit) {
      if (lines > limit) found.add('$what: $lines lines');
    }

    for (final path in _sources()) {
      final source = Syntax(path, skipsBodies: true);
      check(path, source.lineCount, 600);
      final exempt = path.startsWith('test/') || _isProgram(path);
      source.visit(source.unit, (node) {
        final name = _functionNameOf(source, node);
        if (name == null || exempt && name == 'main') return;
        check('$path $name', _linesOf(source, node), 80);
      });
    }
    expect(found, isEmpty);
  });
}

/// The name of the function, member or constructor that [node] is, if any.
String? _functionNameOf(Syntax source, Node node) =>
    switch (source.tree.kind(node)) {
      .function || .constructor => source.nameOf(node),
      _ => null,
    };

/// How many lines there are from the declaration [node], whose body was
/// skipped, to its end.
int _linesOf(Syntax source, Node node) {
  final tree = source.tree;
  final body = tree.nodeAt(
    tree.rightPlace(node),
    tree.kind(node) == .constructor ? 3 : 4,
  );
  final end = tree.kind(body) == .skippedBody ? tree.right(body) : 0;
  final lines = source.positionOf(end).line;
  return lines - source.positionOf(tree.start(node)).line + 1;
}
