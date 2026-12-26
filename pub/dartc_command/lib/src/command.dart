import 'dart:convert' show jsonEncode, utf8;
import 'dart:io';

import 'package:dartc/compiler_api.dart';
import 'package:dartc_sources/dartc_sources.dart';

import 'build.dart';
import 'options.dart';
import 'programs.dart';
import 'tests.dart';
import 'times.dart';
import 'usage.dart';

/// What `tool/build.dart` tells of the version.
const _version = String.fromEnvironment(
  'dartc.version',
  defaultValue: 'from a checkout',
);

/// Does what [arguments] tell, against [libraries], and gives the exit code:
/// 0, 1 if the program has an error, 64 if the command has one, or that of the
/// program that was run.
Future<int> runCommand(
  List<String> arguments,
  StandardLibraries libraries, {
  required StringSink output,
  required StringSink errors,
}) async {
  if (arguments.isEmpty) {
    errors.writeln(usage);
    return 64;
  }
  switch (arguments.first) {
    case '-h' || '--help':
      output.writeln(usage);
      return 0;
    case '--version':
      output.writeln('dartc $_version');
      return 0;
  }
  var writesJson = false;
  try {
    final given = Arguments(arguments);
    if (given.wantsHelp) {
      output.writeln(usageOf(given.command));
      return 0;
    }
    writesJson = given.writesJson;
    return await _do(CommandOptions(given), libraries, output, errors);
  } on UsageError catch (error) {
    errors.writeln(error.message);
    return 64;
  } on Exception catch (failure) {
    // A problem of the program, its assets or its files, which tells itself.
    errors.writeln(switch (failure) {
      _ when writesJson => _dataOf(failure),
      CompileFailure() => failure.describe(Directory.current.path),
      _ => failure,
    });
    return 1;
  }
}

Future<int> _do(
  CommandOptions options,
  StandardLibraries libraries,
  StringSink output,
  StringSink errors,
) async {
  switch (options.command) {
    case .check:
      final declared = options.compile.environment;
      Program.load(options.source, libraries, declared: declared);
      return 0;
    case .run:
      final file = Uri.file(options.source).pathSegments.last;
      return withProgram(options, libraries, output, file, (path, programs) {
        return programs.run(
          () => Process.start(path, options.arguments, mode: .inheritStdio),
        );
      });
    case .test:
      return runTests(options, libraries, output);
    case .build:
      final times = options.reportsTimes ? Times() : null;
      if (options.kind case final kind?) {
        await _writeLibrary(options, kind, libraries, times);
      } else {
        await buildProgram(options, libraries, output, times: times);
      }
      if (times != null) errors.write(times.finish());
      return 0;
  }
}

/// What tools read of [failure]: an object of JSON on each line.
String _dataOf(Exception failure) {
  if (failure is! CompileFailure) {
    return '{"message":${jsonEncode('$failure')}}';
  }
  final lines = StringBuffer();
  for (final problem in failure.problems) {
    if (lines.isNotEmpty) lines.writeln();
    lines.write(
      '{"path":${jsonEncode(problem.path)},"line":${problem.line},'
      '"column":${problem.column},"length":${problem.length},'
      '"message":${jsonEncode(problem.message)},'
      '"text":${jsonEncode(problem.text)}}',
    );
  }
  return '$lines';
}

Future<void> _writeLibrary(
  CommandOptions options,
  LibraryKind kind,
  StandardLibraries libraries,
  Times? times,
) async {
  final (:bytes, :header, :linkedNames) = await buildLibrary(
    options.source,
    kind,
    libraries,
    options.compile,
    name: options.output,
    installName: options.installName,
    times: times,
  );
  if (options.header case final path?) {
    writeOutput(utf8.encode(header), path, isExecutable: false);
  }
  writeLibrary(bytes, linkedNames, options.output, kind);
  times?.end('optimize and write');
}
