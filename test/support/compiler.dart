import 'dart:convert';
import 'dart:io';

import 'package:dartc/compiler_api.dart' show Optimization;
import 'package:dartc_compiler/driver.dart';
import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/source.dart';
import 'package:dartc_compiler/translate.dart';
import 'package:dartc_driver/dartc_driver.dart' show Declaration;
import 'package:test/test.dart';

import 'closure_cases.dart';
import 'hosts.dart';

/// Builds the native artifacts for the driver tests and compiler validation.
Future<void> main() async {
  final source = Directory('test/driver/record_projection')
      .resolveSymbolicLinksSync();
  const output = 'build/test/record_projection';
  final host = Host.native;
  if (host == null || host.target != .macosArm64) {
    throw UnsupportedError('The native SSA fixtures require macOS ARM64.');
  }
  final sdk = await packagedSdk(host.target);
  for (final optimized in [false, true]) {
    final mode = '$output/mir-$optimized';
    CompileOptions options([int? workers]) => CompileOptions(
      target: host.target,
      workers: workers,
      experimentalSsa: true,
      optimizations: {
        for (final pass in Optimization.values)
          if (optimized || pass != .simplifyMir) pass,
      },
    );
    await _compileRuntimeTypes(host, sdk, options(), optimized);
    await _compileObjectCalls(host, sdk, options(), optimized);
    await _compileClosureCalls(host, sdk, options(), optimized);
    for (final (name, body) in [('direct', 'directSum'), ('local', 'sum')]) {
      await _compileCaller(
        host,
        sdk,
        options(),
        File('$source/$name.dart'),
        name: 'sum',
        bodies: [body],
        caller: '$source/caller.c',
        output: '$mode/$name',
      );
    }
    for (final workers in [1, 2]) {
      await _compileCaller(
        host,
        sdk,
        options(workers),
        File('$source/calls.dart'),
        name: 'calls',
        bodies: [
          'first',
          'consume',
          '_sum',
          '_difference',
          '_apply',
          if (!optimized) '_pair',
        ],
        caller: workers == 1 ? '$source/calls.c' : null,
        output: '$mode/calls-$workers',
      );
    }
    for (final (name, bodies) in [
      ('integer_steps', ['identity', 'step', 'callStep']),
      ('math_sqrt', ['root']),
      (
        'math_sqrt_calls',
        [
          'choose',
          '_counted',
          'visits',
          'getterRoot',
          'get:value',
          if (!optimized) 'sqrt',
        ],
      ),
    ]) {
      await _compileCaller(
        host,
        sdk,
        options(),
        File('test/driver/$name.dart').absolute,
        name: name,
        bodies: bodies,
        caller: File('test/driver/$name.c').absolute.path,
        output: 'build/test/$name/mir-$optimized',
      );
    }
    for (final (name, owner) in [
      ('effects', ExecutableBackend.ssa),
      ('throwing', ExecutableBackend.legacy),
      ('escape', ExecutableBackend.legacy),
    ]) {
      final input = File('$source/$name.dart');
      final program = await buildExecutable(
        input.path,
        sdk,
        options(),
        contract: owner == .ssa
            ? SsaExecutableContract(
                requiredBodies: {(library: '${input.uri}', name: 'main')},
              )
            : null,
      );
      if (program.backend != owner) {
        throw StateError(
          '$mode/$name: expected ${owner.name}, got ${program.backend.name}',
        );
      }
      writeProgram(program.bytes, '$mode/$name');
      stdout.writeln('$mode/$name: ${program.backend.name}');
    }
  }
  await _compileHeapValidation(host);
}

Future<void> _compileCaller(
  Host host,
  SdkSources sdk,
  CompileOptions options,
  File input, {
  required String name,
  required List<String> bodies,
  Set<Declaration> importedBodies = const {},
  required String? caller,
  required String output,
}) async {
  Directory(output).createSync(recursive: true);
  final batches = <String?>{};
  final object = await buildLibrary(
    input.path,
    .object,
    sdk,
    name: '$name.o',
    options: options,
    ssaContract: SsaObjectContract(
      onBatch: options.workers == null
          ? null
          : (worker, fragments) {
              if (fragments.isNotEmpty) batches.add(worker);
            },
      requiredBodies: {
        for (final body in bodies) (library: '${input.uri}', name: body),
        ...importedBodies,
      },
    ),
  );
  if (options.workers case final n? when batches.length != n) {
    throw StateError('Expected $n nonempty workers for $name, saw $batches.');
  }
  File('$output/$name.o').writeAsBytesSync(object.bytes);
  File('$output/$name.h').writeAsStringSync(object.header);
  if (caller == null) return;
  final link = await host.compileC([
    '-Wall',
    '-Werror',
    '-I.',
    caller,
    '$name.o',
    '-o',
    'caller',
  ], output);
  if (link.code != 0) throw StateError('$name: ${link.errors}');
}

Future<void> _compileRuntimeTypes(
  Host host,
  SdkSources sdk,
  CompileOptions options,
  bool optimized,
) async {
  final output = 'build/test/runtime_types/mir-$optimized';
  await _compileCaller(
    host,
    sdk,
    options,
    File('test/driver/runtime_types/exercise.dart').absolute,
    name: 'exercise',
    bodies: ['exercise'],
    caller: File('bench/native/runtime_types.c').absolute.path,
    output: output,
  );
  await _strictExecutable(
    File('test/programs/generics/runtime_type_arguments_survive_calls.dart')
        .absolute,
    sdk,
    options,
    '$output/program',
  );
}

Future<void> _compileObjectCalls(
  Host host,
  SdkSources sdk,
  CompileOptions options,
  bool optimized,
) async {
  final output = 'build/test/object_calls/mir-$optimized';
  Directory(output).createSync(recursive: true);
  final full = File(
    'test/programs/classes/objects_keep_identity_across_calls.dart',
  ).absolute;
  for (final (name, input) in [
    ('full', full),
    (
      'overrides',
      File('test/programs/classes/methods_are_chosen_by_the_object.dart')
          .absolute,
    ),
  ]) {
    await _strictExecutable(input, sdk, options, '$output/$name');
  }
  final source = Directory('test/driver/object_calls').absolute.path;
  for (final (name, receivers) in [
    ('known', 'Offset@1'),
    ('variable', 'Counter@0|Offset@1'),
  ]) {
    await _compileCaller(
      host,
      sdk,
      options,
      File('$source/$name.dart'),
      name: 'exercise',
      bodies: ['exercise'],
      importedBodies: {
        (library: '${full.uri}', name: 'throughBase<$receivers>'),
        (library: '${full.uri}', name: 'Offset.apply<Offset@1>'),
      },
      caller: '$source/caller.c',
      output: '$output/$name',
    );
  }
}

Future<void> _compileClosureCalls(
  Host host,
  SdkSources sdk,
  CompileOptions options,
  bool optimized,
) async {
  final output = 'build/test/closure_calls/mir-$optimized';
  Directory(output).createSync(recursive: true);
  final full = File('test/programs/closures/closures_keep_their_context.dart')
      .absolute;
  await _strictExecutable(full, sdk, options, '$output/full');
  await _strictExecutable(
    File('test/programs/closures/closures_share_captured_parameters.dart')
        .absolute,
    sdk,
    options,
    '$output/shared',
  );
  await _strictExecutable(
    File('test/programs/closures/closures_respect_completing_paths.dart')
        .absolute,
    sdk,
    options,
    '$output/completing',
  );
  final source = Directory('test/driver/closure_calls').absolute.path;
  await _compileClosureFallbacks(
    sdk,
    optimized,
    '$source/fallback',
    '$output/fallback',
  );
  for (final (name, bodies) in [
    (
      'immediate',
      ['immediate', if (!optimized) 'immediate.closure@212<context>'],
    ),
    ('escaping', ['counter', 'counter.closure@120<context>']),
    (
      'selected',
      [
        'Gauge.new<Gauge@0>',
        'invoke<fn0|1>',
        if (!optimized) ...['Gauge.add<Gauge@0>', 'Gauge.subtract<Gauge@0>'],
      ],
    ),
  ]) {
    await _compileCaller(
      host,
      sdk,
      options,
      File('$source/$name.dart'),
      name: 'exercise',
      bodies: ['exercise'],
      importedBodies: {
        for (final body in bodies) (library: '${full.uri}', name: body),
      },
      caller: '$source/caller.c',
      output: '$output/$name',
    );
  }
}

Future<void> _compileClosureFallbacks(
  SdkSources sdk,
  bool optimized,
  String source,
  String output,
) async {
  final directory = Directory(output)..createSync(recursive: true);
  final strict = directory.createTempSync('strict-');
  try {
    for (final MapEntry(key: name, value: refusal)
        in closureFallbacks.entries) {
      final args = [
        '$source/$name.dart',
        '--target=macos-arm64',
        if (!optimized) '--no-simplify-mir',
      ];
      final report = StringBuffer(), errors = StringBuffer();
      final unwritten = '${strict.path}/$name';
      final status = await runCommand(
        [...args, '--require-ssa', '-o', unwritten],
        output: report,
        errors: errors,
        sdk: (_) => sdk,
      );
      if (status != 1 ||
          !'$errors'.contains(refusal) ||
          strict.listSync().isNotEmpty) {
        throw StateError(
          '$name: expected strict SSA refusal "$refusal" ($status): $errors',
        );
      }
      report.clear();
      errors.clear();
      final fallback = await runCommand(
        [
          ...args,
          '--experimental-ssa',
          '--report-backend',
          '-o',
          '$output/$name',
        ],
        output: report,
        errors: errors,
        sdk: (_) => sdk,
      );
      final backend = '$report'.split('\n').first;
      if (fallback != 0 ||
          !(backend.startsWith('backend=legacy ') ||
              backend.startsWith('backend=mixed '))) {
        throw StateError(
          '$name: expected fallback ($fallback): $report$errors',
        );
      }
      stdout.writeln('$output/$name: $backend');
    }
  } finally {
    strict.deleteSync(recursive: true);
  }
}

Future<void> _strictExecutable(
  File input,
  SdkSources sdk,
  CompileOptions options,
  String output,
) async {
  final program = await buildExecutable(
    input.path,
    sdk,
    options,
    requireSsa: true,
    contract: SsaExecutableContract(
      requiredBodies: {(library: '${input.uri}', name: 'main')},
    ),
  );
  writeProgram(program.bytes, output);
}

/// Checks the real collector and idle loop using a test clock in dart:async.
Future<void> _compileHeapValidation(Host host) async {
  final files = await packagedSdkFiles();
  final validationSdk = sdkFor(host.target, {
    ...files,
    'native/async/heap_checks.dart': File('tool/validation/heap_checks.dart')
        .readAsStringSync(),
  });
  final input = File('build/test/heap/main.dart')..createSync(recursive: true);
  input.writeAsStringSync(
    "import 'dart:async';\nvoid main() => checkHeapReuse();\n",
  );
  final bytes = await buildProgram(
    input.absolute.path,
    validationSdk,
    CompileOptions(target: host.target, namesFunctions: true),
  );
  writeProgram(bytes, 'build/test/heap/reuse');
}

/// The SDK running the tests.
final String hostSdk = File(Platform.resolvedExecutable).parent.parent.path;

/// Writes [files] to a fresh directory, removed after the test.
Directory writeSources(Map<String, String> files) {
  final directory = Directory(
    Directory.systemTemp
        .createTempSync('dartc-source-')
        .resolveSymbolicLinksSync(),
  );
  addTearDown(() => directory.deleteSync(recursive: true));
  files.forEach((name, text) {
    File('${directory.path}/$name')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(text);
  });
  return directory;
}

/// The workspace package config with absolute roots for temporary projects.
String workspacePackageConfig() {
  final file = File('.dart_tool/package_config.json').absolute;
  final config = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
  final packages = (config['packages'] as List<Object?>)
      .cast<Map<String, Object?>>();
  for (final package in packages) {
    final root = file.uri.resolve(package['rootUri'] as String);
    package['rootUri'] = Directory.fromUri(root).uri.toString();
  }
  return jsonEncode(config);
}

/// A directory with [files] that can use the workspace packages.
Directory writePackageSources(Map<String, String> files) => writeSources({
  ...files,
  '.dart_tool/package_config.json': workspacePackageConfig(),
});

Future<SourceProgram> load(String source) async {
  final directory = writeSources({'main.dart': source});
  return loadProgram('${directory.path}/main.dart', sdk: await packagedSdk());
}

Future<HirModule> translate(String source) async =>
    translateProgram(await load(source));

/// Matches a failure whose problems print as [problems] after their file name.
Matcher failsWith(List<String> problems) => throwsA(
  isA<CompileFailure>().having(
    (failure) => [
      for (final problem in failure.problems)
        '$problem'.substring(problem.path.lastIndexOf('/') + 1),
    ],
    'problems',
    problems,
  ),
);
