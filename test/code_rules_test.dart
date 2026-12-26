// CI runs these before every other job, and so leaves them out of the rest.
@Tags(['rules'])
library;

import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:test/test.dart';

import 'support/citations.dart';
import 'support/dependencies.dart';
import 'support/library_names.dart';
import 'support/number_records.dart';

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

/// Whether [path] belongs to our dart:core, which is only valid as an SDK
/// library, so its interface test analyzes it. Its parts run on the Dart VM
/// in a library of their own.
bool _isOwnCore(String path) => const [
  'pub/dartc_libraries/lib/core/',
  'pub/dartc_libraries/test/support/core.dart',
  'pub/dartc_libraries/test/vm/core/',
].any(path.startsWith);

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
    final analysis = AnalysisContextCollection(
      includedPaths: [Directory('pub').absolute.path],
    );
    addTearDown(analysis.dispose);
    final excluded = [
      for (final path in _sources(['pub/*.dart']))
        if (!_isOwnCore(path) &&
            !analysis.contexts.any(
              (context) =>
                  context.contextRoot.isAnalyzed(File(path).absolute.path),
            ))
          path,
    ];
    expect(excluded, isEmpty);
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
      final unit = parseString(
        content: File(path).readAsStringSync(),
        path: path,
        throwIfDiagnostics: false,
      ).unit;
      check(path, unit.lineInfo.lineCount - 1, 600);
      final exempt = path.startsWith('test/') || _isProgram(path);
      unit.accept(
        _Functions(unit, (name, lines) {
          if (!(exempt && name == 'main')) check('$path $name', lines, 80);
        }),
      );
    }
    expect(found, isEmpty);
  });
}

/// Calls [_found] with the name and length of each function with a body.
final class _Functions(
  final CompilationUnit _unit,
  final void Function(String name, int lines) _found,
) extends RecursiveAstVisitor<void> {
  void _measure(AstNode node, String name) {
    final lines = _unit.lineInfo;
    _found(
      name,
      lines.getLocation(node.end).lineNumber -
          lines.getLocation(node.offset).lineNumber +
          1,
    );
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    _measure(node, node.name.lexeme);
    super.visitFunctionDeclaration(node);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    if (node.body is! EmptyFunctionBody) _measure(node, node.name.lexeme);
    super.visitMethodDeclaration(node);
  }

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) {
    _measure(node, node.name?.lexeme ?? 'new');
    super.visitConstructorDeclaration(node);
  }
}
