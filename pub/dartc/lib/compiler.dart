/// Compilation from Dart source to native programs and libraries.
///
/// The functions run the `dartc` of the version of this package, as its command
/// does: what they build is what `dartc build` builds, with the build hooks and
/// the packages of a project.
library;

import 'dart:convert';
import 'dart:io';

import 'src/api/options.dart';
import 'src/api/problem.dart';
import 'src/api/target.dart';
import 'src/program.dart';

export 'src/api/options.dart';
export 'src/api/problem.dart';
export 'src/api/target.dart';

/// Compiles the program at [path] to the executable [output], which it replaces
/// once that is complete.
///
/// Throws [CompileFailure] if the program has an error or is not supported yet,
/// [RangeError] if [options] allow no thread, and [ProcessException] if there is
/// no dartc to run or it cannot do this for another reason, like a file that it
/// cannot write.
Future<void> compileProgram(
  String path,
  String output, [
  CompileOptions options = const CompileOptions(),
]) => _build(path, output, options);

/// Compiles the library at [path] to [output], which it replaces once that is
/// complete.
///
/// On macOS, [output] also identifies a shared library to programs that link
/// against it. Throws as [compileProgram] does.
Future<CompiledLibrary> compileLibrary(
  String path,
  LibraryKind kind,
  String output, {
  CompileOptions options = const CompileOptions(),
}) async {
  final directory = await Directory.systemTemp.createTemp('dartc-');
  try {
    final header = File('${directory.path}/library.h');
    await _build(path, output, options, [
      ...['--emit', kind.name, '--header', header.path],
      if (options.isolatePerThread) '--isolate-per-thread',
    ]);
    final hasNames = options.target.system == .windows && kind == .shared;
    return CompiledLibrary._(
      await header.readAsString(),
      hasNames
          ? output.replaceFirst(
              RegExp(r'(\.dll)?$', caseSensitive: false),
              '.lib',
            )
          : null,
    );
  } finally {
    await directory.delete(recursive: true);
  }
}

/// What there is to know of a library beside its file.
final class CompiledLibrary._(
  /// The declarations of its functions for C and C++.
  final String header,

  /// The path of the import library, which the linkers of Windows read in place
  /// of a shared library. It is beside that, and null for all others.
  final String? importLibrary,
);

Future<void> _build(
  String path,
  String output,
  CompileOptions options, [
  List<String> more = const [],
]) async {
  if (options.threads case final n? when n < 1) {
    throw RangeError.range(n, 1, null, 'threads');
  }
  final arguments = [
    ...['build', File(path).absolute.path, '-o', File(output).absolute.path],
    ...['--target', options.target.label, '--diagnostics', 'json'],
    if (!options.optimize) '--no-optimize',
    if (options.enableAsserts) '--enable-asserts',
    if (options.symbols) '--symbols',
    if (options.threads case final n?) ...['--threads', '$n'],
    for (final MapEntry(:key, :value) in options.define.entries)
      '-D$key=$value',
    ...more,
  ];
  final dartc = await findDartc();
  final run = await Process.run(
    dartc,
    arguments,
    stdoutEncoding: utf8,
    stderrEncoding: utf8,
  );
  if (run.exitCode == 0) return;
  final problems = <SourceProblem>[], others = <String>[];
  for (final line in const LineSplitter().convert(run.stderr as String)) {
    switch (_dataOf(line)) {
      case {
        'path': final String path,
        'line': final int line,
        'column': final int column,
        'message': final String message,
        'text': final String? text,
        'length': final int length,
      }:
        problems.add(
          SourceProblem(
            path,
            line,
            column,
            message,
            text: text,
            length: length,
          ),
        );
      case {'message': final String message}:
        others.add(message);
      case _:
        others.add(line);
    }
  }
  if (problems.isNotEmpty) throw CompileFailure(problems);
  throw ProcessException(dartc, arguments, others.join('\n'), run.exitCode);
}

/// The JSON of [line], or null if it is something else, like the trace of an
/// error in dartc itself.
Object? _dataOf(String line) {
  try {
    return jsonDecode(line);
  } on FormatException {
    return null;
  }
}
