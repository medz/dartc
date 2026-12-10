import 'dart:convert';
import 'dart:io';

// Each portable suite has a minimum number of cases a root VM run must see.
const _portable = {
  'dartc_object': {'test/macho_archive_test.dart': 2},
};

// Package-local configuration or native assets need a separate invocation.
// Name the workspace package and the reason not to run it from the root.
const _packageLocal = <String, String>{};

Future<void> main(List<String> arguments) async {
  if (arguments.isNotEmpty) {
    stderr.writeln('Usage: dart tool/test_package_units.dart');
    exitCode = 64;
    return;
  }
  final root = Directory(
    File.fromUri(Platform.script).parent.parent.resolveSymbolicLinksSync(),
  );
  try {
    final (:suites, :localRoutes) = selectPackageUnitSuites(
      root,
      _members(root),
      _portable,
      packageLocal: _packageLocal,
    );
    for (final MapEntry(key: path, value: reason) in localRoutes.entries) {
      stdout.writeln('Run separately in $path: dart test ($reason)');
    }
    await _run(root, suites);
  } catch (error) {
    stderr.writeln('Workspace package tests: $error');
    exitCode = 1;
  }
}

Map<String, Directory> _members(Directory root) {
  final result = Process.runSync(Platform.resolvedExecutable, [
    'pub',
    'workspace',
    'list',
    '--json',
  ], workingDirectory: root.path);
  if (result.exitCode != 0) {
    throw StateError('Could not list the Pub workspace: ${result.stderr}');
  }
  final list = _json(result.stdout as String)['packages'] as List<Object?>;
  final pub = root.uri.resolve('pub/');
  return {
    for (final member in list.cast<Map<String, Object?>>())
      if (Directory(member['path'] as String) case final directory
          when directory.parent.uri == pub)
        member['name'] as String: directory,
  };
}

/// Selects portable unit suites and reports separate package-local routes.
({Map<String, int> suites, Map<String, String> localRoutes})
selectPackageUnitSuites(
  Directory root,
  Map<String, Directory> members,
  Map<String, Map<String, int>> portable, {
  Map<String, String> packageLocal = const {},
}) {
  for (final name in {...portable.keys, ...packageLocal.keys}) {
    if (!members.containsKey(name)) _fail('Not a Pub member: $name');
  }
  final suites = <String, int>{}, localRoutes = <String, String>{};
  for (final name in members.keys.toList()..sort()) {
    final member = members[name]!;
    final tests = Directory.fromUri(member.uri.resolve('test/'));
    final files = {
      if (tests.existsSync())
        for (final file
            in tests
                .listSync(recursive: true, followLinks: false)
                .whereType<File>())
          if (file.path.endsWith('_test.dart')) _relative(member, file.path),
    };
    final expected = portable[name];
    final path = _relative(root, member.path);
    if (packageLocal[name] case final reason?) {
      if (expected != null || files.isEmpty) {
        _fail('$name must have suites in only its package-local route.');
      }
      localRoutes[path] = reason;
      continue;
    }
    if (expected == null) {
      if (files.isNotEmpty) {
        throw StateError('$name needs a portable or package-local test route.');
      }
      continue;
    }
    final registered = expected.keys.toSet();
    final missing = registered.difference(files),
        extra = files.difference(registered);
    if (missing.isNotEmpty || extra.isNotEmpty) {
      _fail('$name: missing test suites $missing; unlisted suites $extra');
    }
    const localInputs = ['dart_test.yaml', 'hook/build.dart', 'hook/link.dart'];
    for (final path in localInputs) {
      if (File.fromUri(member.uri.resolve(path)).existsSync()) {
        _fail('$name has $path; give it a package-local test route.');
      }
    }
    for (final MapEntry(key: file, value: count) in expected.entries) {
      if (count < 1) _fail('$name/$file must expect at least one case.');
      suites['$path/$file'] = count;
    }
  }
  return (suites: suites, localRoutes: localRoutes);
}

Future<void> _run(Directory root, Map<String, int> expected) async {
  if (expected.isEmpty) _fail('No portable package suites selected.');
  final work = Directory.systemTemp.createTempSync('dartc-package-units-');
  try {
    final receipt = File.fromUri(work.uri.resolve('receipt.jsonl'));
    final test = await Process.start(
      Platform.resolvedExecutable,
      [
        'test',
        '--platform=vm',
        '--no-retry',
        '--file-reporter=json:${receipt.path}',
        ...(expected.keys.toList()..sort()),
      ],
      workingDirectory: root.path,
      mode: ProcessStartMode.inheritStdio,
    );
    final status = await test.exitCode;
    if (status != 0) throw StateError('dart test exited $status.');
    final total = verifyPackageUnitReceipt(receipt.readAsLinesSync(), expected);
    stdout.writeln('Portable package tests passed ($total cases).');
  } finally {
    work.deleteSync(recursive: true);
  }
}

/// Counts only completed, non-skipped cases in the selected suites.
int verifyPackageUnitReceipt(
  Iterable<String> lines,
  Map<String, int> expected,
) {
  final suites = <int, String>{}, running = <int, (int, String)>{};
  final passed = <String, int>{};
  var complete = false;
  for (final line in lines) {
    if (complete) _fail('The test receipt has events after completion.');
    final event = _json(line);
    switch (event['type']) {
      case 'suite':
        final suite = event['suite'] as Map<String, Object?>;
        final path = suite['path'] as String;
        suites[suite['id'] as int] = path.replaceAll(
          Platform.pathSeparator,
          '/',
        );
      case 'testStart':
        final test = event['test'] as Map<String, Object?>;
        final id = test['id'] as int;
        if (running.containsKey(id)) _fail('Test $id started twice.');
        running[id] = (test['suiteID'] as int, test['name'] as String);
      case 'testDone':
        final id = event['testID'] as int;
        final (suite, name) =
            running.remove(id) ?? _fail('Test $id completed without a start.');
        if (event['hidden'] as bool) continue;
        final path = suites[suite] ?? _fail('Test $id has no suite.');
        if (event['skipped'] != false || event['result'] != 'success') {
          _fail('$path: case did not pass without skipping: $name');
        }
        passed.update(path, (count) => count + 1, ifAbsent: () => 1);
      case 'done':
        if (event['success'] != true) {
          _fail('The test receipt did not succeed.');
        }
        complete = true;
    }
  }
  if (!complete) _fail('The test receipt did not record completion.');
  if (running.isNotEmpty) {
    _fail(
      'Unfinished tests in the receipt: ${running.values.map((t) => t.$2)}',
    );
  }
  var total = 0;
  for (final MapEntry(key: path, value: minimum) in expected.entries) {
    final count = passed.remove(path) ?? 0;
    if (count < minimum) {
      _fail('$path: expected at least $minimum cases, ran $count.');
    }
    total += count;
  }
  if (passed.isNotEmpty) _fail('Unexpected suites in receipt: $passed');
  return total;
}

Never _fail(String message) => throw StateError(message);

String _relative(Directory directory, String path) => path
    .substring(directory.path.length + 1)
    .replaceAll(Platform.pathSeparator, '/');

Map<String, Object?> _json(String text) =>
    jsonDecode(text) as Map<String, Object?>;
