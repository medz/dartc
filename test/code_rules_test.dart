import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:test/test.dart';

import 'support/citations.dart';
import 'support/dependencies.dart';

/// Files and functions that were longer before the limits were checked, with
/// their lengths then. They may shrink but not grow.
const _longer = {
  'src/lib/src/translate/expression.dart': 603,
  'src/lib/src/hir/verify.dart _checkInstruction': 84,
  'src/lib/src/lir/fold.dart foldFunction': 91,
  'src/lib/src/lower/function.dart _instruction': 96,
  'src/lib/src/lower/lower.dart lowerProgram': 81,
  'src/lib/src/lower/machine.dart lower': 108,
  'src/lib/src/lower/native_ports.dart _makeNativePort': 85,
  'src/lib/src/lower/native_ports.dart _postToPort': 85,
  'src/lib/src/optimize/calls.dart _measure': 101,
  'src/lib/src/translate/closures.dart _create': 84,
  'src/lib/src/translate/dispatch.dart _adapt': 98,
};

/// The Dart files and lines of the existing compiler in `src/`. Wiring to
/// `pub/` raises them and deleting what `pub/` replaces lowers them.
const _legacy = (files: 337, lines: 58212);

/// The files of this repository matching [patterns], without the official
/// sources.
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
      if (path.isNotEmpty &&
          !path.startsWith('src/sdk/std/') &&
          File(path).existsSync())
        path,
  ];
}

/// Whether [path] is a program that tests compile, whose comments the
/// formatter would move away from their statements.
bool _isProgram(String path) => path.startsWith('test/programs/');

void main() {
  test('analysis finds nothing', () {
    final result = Process.runSync('dart', ['analyze', '--fatal-infos']);
    expect(result.exitCode, 0, reason: '${result.stdout}');
  });

  test('code is formatted', () {
    final files = [
      for (final path in _sources())
        if (!_isProgram(path) && !path.startsWith('src/sdk/')) path,
    ];
    final result = Process.runSync('dart', [
      'format',
      '--output=none',
      '--set-exit-if-changed',
      ...files,
    ]);
    expect(result.exitCode, 0, reason: '${result.stdout}');
  });

  test('compiler dependencies follow the package and phase boundaries', () {
    expect(dependencyViolations(_sources()), isEmpty);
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

  test('src/ has the files and lines recorded for it', () {
    final legacy = [
      for (final path in _sources())
        if (path.startsWith('src/')) path,
    ];
    final lines = legacy.fold(
      0,
      (sum, path) => sum + File(path).readAsLinesSync().length,
    );
    expect(
      (files: legacy.length, lines: lines),
      _legacy,
      reason: 'New capability goes into pub/. Record the new size in _legacy.',
    );
  });

  test('files have at most 600 lines and functions at most 80', () {
    final found = <String>[];
    void check(String what, int lines, int limit) {
      if (lines > (_longer[what] ?? limit)) found.add('$what: $lines lines');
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
