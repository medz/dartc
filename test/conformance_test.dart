@TestOn('mac-os')
@Tags(['conformance'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

/// Runs co19, the official conformance suite, through `pub/`.
///
/// A run-time test passes by exiting normally. A static error test passes when
/// every problem reported is on a line that its `[analyzer]` markers name.
void main() {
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
      () => switch (_errorLines(source)) {
        final lines? => _refused(path, lines),
        null => buildAndRun(path),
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

/// The 1-based lines that the test marks as errors, or null for a run-time
/// test. An empty set accepts an error on any line.
Set<int>? _errorLines(String source) {
  if (source.contains('@compile-error')) return {};
  if (!source.contains('// [analyzer]')) return null;
  final lines = source.split('\n');
  final marked = <int>{};
  for (final (i, line) in lines.indexed) {
    if (!line.trimLeft().startsWith('// [analyzer]')) continue;
    var code = i - 1;
    while (lines[code].trimLeft().startsWith('//')) {
      code--;
    }
    marked.add(code + 1);
  }
  return marked;
}

Future<void> _refused(String path, Set<int> lines) async {
  final file = File(path).absolute.path;
  try {
    await build(path);
  } on CompileFailure catch (failure) {
    final here = [
      for (final problem in failure.problems)
        if (!isUnsupported(problem) && File(problem.path).absolute.path == file)
          problem.line,
    ];
    expect(here, isNotEmpty, reason: '$failure');
    if (lines.isNotEmpty) {
      expect(here.toSet().difference(lines), isEmpty, reason: '$failure');
    }
    return;
  }
  fail('Expected a compile-time error on line ${lines.join(', ')}.');
}
