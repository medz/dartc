import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'compile.dart';

/// Runs co19, the official conformance suite, through `pub/` alone, or in
/// the default [mixed] build, where the existing compiler builds what `pub/`
/// does not support yet.
///
/// A run-time test passes by exiting normally. A static error test passes when
/// every problem reported is on a line that its `[analyzer]` markers name.
/// Each test prints a `co19` line with its kind, and a mixed run-time test
/// also the backend that built it and how many of its functions `pub/` built,
/// for `tool/co19_report.dart`.
void co19({required bool mixed}) {
  const root = 'third_party/co19';
  final tests = [
    for (final area in [
      'Language',
      'LanguageFeatures',
      'LibTest',
      'TypeSystem',
    ])
      for (final file in Directory('$root/$area').listSync(recursive: true))
        if (file is File && _test.hasMatch(file.path)) file.path,
  ]..sort();
  for (final path in tests) {
    final source = File(path).readAsStringSync();
    test(
      path.substring(root.length + 1),
      () => switch (_errors(path)) {
        final marked? => _refused(
          mixed ? (path) => buildDefault(path) : build,
          path,
          marked,
        ),
        null => mixed ? _buildAndRunMixed(path) : _buildAndRun(path),
      },
      skip: _outOfScope(source),
    );
  }
}

final _test = RegExp(r'_t\d+\.dart$');

/// The libraries a test may import. The others are for the web or mirrors.
const _libraries = {
  'async',
  'collection',
  'convert',
  'core',
  'developer',
  'ffi',
  'io',
  'isolate',
  'math',
  'typed_data',
};

/// Why the test is not for dartc, if it is not.
String? _outOfScope(String source) {
  if (RegExp(
    r'^// SharedOptions=.*--enable-experiment',
    multiLine: true,
  ).hasMatch(source)) {
    return 'needs an experiment that Dart 3.14 does not have';
  }
  if (RegExp(r'//#').hasMatch(source)) return 'is a multitest';
  for (final library in RegExp(
    r'''import\s+['"]dart:(\w+)''',
  ).allMatches(source)) {
    if (!_libraries.contains(library[1])) {
      return 'imports dart:${library[1]}, which dartc leaves out';
    }
  }
  if (source.contains('// [cfe]') && !source.contains('// [analyzer]')) {
    return 'expects an error from the common front end only';
  }
  return null;
}

/// The files of the test at [path] that mark errors, by absolute path, or
/// null for a run-time test. A test can mark errors in the libraries and
/// parts it refers to.
Map<String, Set<int>>? _errors(String path) {
  final marked = <String, Set<int>>{};
  final pending = [File(path).absolute.path], seen = <String>{};
  while (pending.isNotEmpty) {
    final file = File(pending.removeLast());
    // A test may refer to a missing file to see it refused.
    if (!seen.add(file.path) || !file.existsSync()) continue;
    final source = file.readAsStringSync();
    if (_errorLines(source) case final lines?) marked[file.path] = lines;
    for (final reference in _reference.allMatches(source)) {
      if (!reference[1]!.contains(':')) {
        pending.add(file.parent.uri.resolve(reference[1]!).toFilePath());
      }
    }
  }
  return marked.isEmpty ? null : marked;
}

final _reference = RegExp(
  r'''^\s*(?:import|export|part)\s+['"]([^'"]+)['"]''',
  multiLine: true,
);

/// The 1-based lines that [source] marks as errors, or null if it marks none.
/// An empty set accepts an error on any line. A static warning is not an
/// error, so a program with one still runs.
/// [Errors and warnings](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L1319-L1324)
Set<int>? _errorLines(String source) {
  if (source.contains('@compile-error')) return {};
  final lines = source.split('\n');
  final marked = <int>{};
  for (final (i, line) in lines.indexed) {
    final marker = line.trimLeft();
    if (!marker.startsWith('// [analyzer]') ||
        marker.contains('STATIC_WARNING')) {
      continue;
    }
    var code = i - 1;
    while (lines[code].trimLeft().startsWith('//')) {
      code--;
    }
    marked.add(code + 1);
  }
  return marked.isEmpty ? null : marked;
}

Future<void> _refused(
  Future<Object> Function(String) build,
  String path,
  Map<String, Set<int>> marked,
) async {
  _report({'kind': 'static'});
  try {
    await build(path);
  } on CompileFailure catch (failure) {
    final found = [
      for (final problem in failure.problems)
        if (!isUnsupported(problem))
          if (marked[File(problem.path).absolute.path] case final lines?)
            (lines, problem.line),
    ];
    expect(found, isNotEmpty, reason: '$failure');
    final unmarked = [
      for (final (lines, line) in found)
        if (lines.isNotEmpty && !lines.contains(line)) line,
    ];
    expect(unmarked, isEmpty, reason: '$failure');
    return;
  }
  fail('Expected a compile-time error in ${marked.keys.join(', ')}.');
}

Future<void> _buildAndRun(String path) {
  _report({'kind': 'runtime'});
  return buildAndRun(path);
}

Future<void> _buildAndRunMixed(String path) async {
  _report({'kind': 'runtime'});
  final built = await unlessUnsupported(buildDefault(path));
  if (built == null) return;
  final (:executable, :backend, functions: (:pub, :all)) = built;
  _report({'backend': backend.name, 'pub': pub, 'all': all});
  await expectRuns(executable);
}

/// Prints what `tool/co19_report.dart` reads of the current test.
void _report(Map<String, Object> facts) => print('co19 ${jsonEncode(facts)}');
