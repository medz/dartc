import 'dart:convert' show jsonEncode;
import 'dart:io';

import 'test_files.dart';

/// The exit code of tests that pass. It is not 0, which a test may end the
/// process with before others have run. Tests that fail give 1.
const passed = 79;

/// That of a file of which no test is chosen, or for which a preset is missing,
/// as the errors then say.
const notChosen = 80;

/// That of a file that is skipped, as the output then says.
const skipped = 81;

/// The program that runs the tests of the one of [files] whose number it is
/// given, and then what the command line says to `package:test`. That reads
/// this and `dart_test.yaml` itself, so both mean here what they mean there.
/// Nothing that the tests leave open keeps the program from ending.
String testProgramOf(List<TestFile> files) {
  final tests = StringBuffer(), imports = StringBuffer();
  for (var i = 0; i < files.length; i++) {
    final TestFile(:path, :timeout, :tags) = files[i];
    final uri = jsonEncode('${File(path).absolute.uri}')
        .replaceAll(r'$', r'\$');
    imports.writeln('import $uri as t$i;');
    // A comment can be at the end of each.
    tests.writeln(
      '  (t$i.main, Metadata('
      '${timeout == null ? '' : 'timeout: $timeout\n, '}'
      '${tags == null ? '' : 'tags: $tags\n.tags'})),',
    );
  }
  return '''
import 'dart:io';
import 'dart:async';
import 'package:test/test.dart' show Tags, Timeout;
import 'package:test_api/backend.dart' hide Declarer, Invoker;
import 'package:test_api/src/backend/declarer.dart';
import 'package:test_api/src/backend/invoker.dart';
import 'package:test_core/src/runner/configuration.dart';
import 'package:test_core/src/runner/engine.dart';
import 'package:test_core/src/runner/plugin/environment.dart';
import 'package:test_core/src/runner/reporter/failures_only.dart';
import 'package:test_core/src/runner/runner_suite.dart';
import 'package:test_core/src/runner/suite.dart';
import 'package:test_core/src/util/io.dart' show currentOS;
$imports
final _tests = <(Function, Metadata)>[
$tests];

$_runner''';
}

const _runner =
    '''
Future<void> main(List<String> arguments) async {
  final code = await _run(arguments);
  await stdout.flush();
  exit(code);
}

Future<int> _run(List<String> arguments) async {
  final (main, metadata) = _tests[int.parse(arguments.first)];
  final file = File('dart_test.yaml');
  final Configuration given;
  try {
    given = Configuration.parse(arguments.sublist(1));
  } on FormatException catch (error) {
    stderr.writeln(error.message);
    return $notChosen;
  }
  var all = given;
  try {
    if (file.existsSync()) all = Configuration.load(file.path).merge(given);
  } on FormatException catch (error) {
    stderr.writeln(error);
    return 1;
  }
  for (final preset in given.chosenPresets) {
    if (all.knownPresets.contains(preset)) continue;
    stderr.writeln('There is no preset "\$preset" in dart_test.yaml.');
    return $notChosen;
  }
  final platform = SuitePlatform(
    Runtime.vm,
    compiler: Compiler.exe,
    os: currentOS,
  );
  final own = all.suiteDefaults
      .merge(SuiteConfiguration.fromMetadata(metadata))
      .forPlatform(platform);
  if (all.excludeTags.evaluate(own.metadata.tags.contains) ||
      !own.metadata.testOn.evaluate(platform)) {
    return $notChosen;
  }
  bool chooses(String name, Metadata metadata) {
    final has = metadata.tags.contains;
    return all.globalPatterns.every(name.contains) &&
        all.includeTags.evaluate(has) &&
        !all.excludeTags.evaluate(has);
  }
  if (own.metadata.skip && !own.runSkipped) {
    if (!chooses('', own.metadata)) return $notChosen;
    print('skipped, \${own.metadata.skipReason ?? 'as dart_test.yaml says'}');
    return $skipped;
  }
  final declarer = Declarer(metadata: own.metadata);
  await declarer.declare(
    () => main is Object? Function() ? main() : main(const <String>[]),
  );
  final suite = RunnerSuite(
    const PluginEnvironment(),
    own,
    declarer.build(),
    platform,
  );
  final chosen = suite.filter((test) => chooses(test.name, test.metadata));
  // A file without tests passes unless some are asked for.
  if (chosen.group.entries.isEmpty &&
      (arguments.length > 1 || suite.group.entries.isNotEmpty)) {
    return $notChosen;
  }
  final engine = Engine()
    ..suiteSink.add(chosen)
    ..suiteSink.close();
  FailuresOnlyReporter.watch(
    engine,
    stdout,
    color: false,
    printPath: false,
    printPlatform: false,
  );
  final success = await all.asCurrent(
    () => runZoned(
      () => Invoker.guard(engine.run),
      zoneValues: {#test.declarer: declarer},
    ),
  );
  return success ?? false ? $passed : 1;
}
''';
