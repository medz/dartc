import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:test/test.dart';

import '../tool/acceptance.dart' show benchmarkErrors;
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

/// Deleting a legacy caller lowers these counts. The base diff in
/// tool/acceptance.dart checks additions even if the totals fall.
const _legacy = (files: 309, lines: 53534);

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
  test('compiler dependencies follow the package and phase boundaries', () {
    expect(dependencyViolations(_sources()), isEmpty);
  });

  test('the analyzer covers every Dart source in pub/', () {
    final analysis = AnalysisContextCollection(
      includedPaths: [Directory('pub').absolute.path],
    );
    addTearDown(analysis.dispose);
    final excluded = [
      for (final path in _sources(['pub/*.dart']))
        if (!analysis.contexts.any(
          (context) => context.contextRoot.isAnalyzed(File(path).absolute.path),
        ))
          path,
    ];
    expect(excluded, isEmpty);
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
    expect(_sources(['*.py', '*.sh', '*.jq', '*.js', '*.rb', '*.pl']), isEmpty);
  });

  test('native comparisons cover the head, every host and every result', () {
    final head = 'a' * 40, digest = 'b' * 64;
    String block(String target, {String? after, int? time, String? mode}) {
      final record = jsonEncode({
        'before': 'c' * 40,
        'after': after ?? head,
        'target': target,
        'options': [?mode],
        'program': 'lists',
        if (time == null)
          'unchanged': [digest, digest]
        else
          'microseconds': {
            'c': 12,
            'dartc': time,
            'assembly': 9,
            'control': 12,
          },
      });
      return '```dartc-benchmark\n$record\n```\n';
    }

    final arm = block('macos-arm64') + block('linux-arm64', time: 11);
    final old = block('linux-x64', after: 'd' * 40, time: 12);
    final complete = arm + block('linux-x64', time: 10, mode: '--only-ssa');
    expect(benchmarkErrors(arm + old, head).single, contains('linux-x64'));
    expect(benchmarkErrors(complete, head), isEmpty);
    for (final mode in ['--no-ssa', '--require-ssa', '--experimental-ssa']) {
      final invalid = block('linux-x64', mode: mode);
      expect(
        benchmarkErrors(arm + invalid, head),
        contains(startsWith('Missing native evidence')),
      );
    }
    final loss = block('linux-x64', time: 14);
    expect(benchmarkErrors(complete + loss, head).single, contains('slower'));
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
      reason: 'Retire legacy code with its callers and update _legacy.',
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
