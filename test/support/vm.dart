import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart' show addTearDown;

import 'official.dart';

const _package = 'pub/dartc_libraries';

/// A copy of `dartc_libraries` that runs on the Dart VM: its libraries with
/// test/support/primitives.dart in place of the operations that only the
/// compiler has. Returns the package configuration that names the copy.
///
/// With [withEvents], the VM runs the events, so that a library can use
/// dart:async of the VM. Without, dart:async itself is ours.
Future<File> openOnVm({bool withEvents = false}) async {
  final copy = Directory.systemTemp.createTempSync('dartc_libraries_vm_');
  final lib = Directory('${copy.path}/lib')..createSync();
  final replaced = {
    'primitives.dart': 'primitives.dart',
    'bytes.dart': 'bytes.dart',
    'async/future_or.dart': 'future_or.dart',
    'core/core.dart': 'core.dart',
    if (withEvents) 'event_loop.dart': 'event_loop.dart',
  };
  for (final file in Directory('$_package/lib').listSync(recursive: true)) {
    final name = file.path.substring('$_package/lib/'.length);
    switch (file) {
      case Directory():
        Directory('${lib.path}/$name').createSync(recursive: true);
      case File():
        final source = replaced[name];
        final path = source == null
            ? file.path
            : '$_package/test/support/$source';
        Link('${lib.path}/$name')
            .createSync(File(path).absolute.path, recursive: true);
    }
  }

  final used = (await Isolate.packageConfig)!;
  final config =
      jsonDecode(File.fromUri(used).readAsStringSync()) as Map<String, Object?>;
  for (final package in config['packages'] as List<Object?>) {
    final entry = package as Map<String, Object?>;
    entry['rootUri'] = entry['name'] == 'dartc_libraries'
        ? copy.uri.toString()
        : used.resolve(entry['rootUri'] as String).toString();
  }
  return File('${copy.path}/package_config.json')
    ..writeAsStringSync(jsonEncode(config));
}

/// Copies the test at [path] of the package, and what it imports from test/support, next to
/// [config]. The file or directory in test/vm that holds it names the library
/// it tests, of which it gets ours, unless it needs that of the VM as well and
/// imports ours itself.
File copyTest(File config, String path) {
  final source = File('$_package/$path').readAsStringSync();
  final name = path.split('/')[2].split('.').first;
  final ours = "'package:dartc_libraries/$name/$name.dart'";
  for (final import in RegExp("'../../(support/.*)'").allMatches(source)) {
    copyTest(config, 'test/${import[1]}');
  }
  return File('${config.parent.path}/$path')
    ..createSync(recursive: true)
    ..writeAsStringSync(
      source.contains(ours)
          ? source
          : source.replaceFirst("'dart:$name'", ours),
    );
}

/// Runs the Dart program at [path] with asserts and the packages of [config].
/// It ends with the test, and at once if somebody interrupts that.
Future<ProcessResult> runOnVm(File config, String path) async {
  final process = await Process.start(officialDart, [
    '--packages=${config.path}',
    '--enable-asserts',
    path,
  ]);
  void stop([ProcessSignal? _]) => process.kill(ProcessSignal.sigkill);
  final interrupts = [
    for (final signal in [ProcessSignal.sigint, ProcessSignal.sigterm])
      signal.watch().listen(stop),
  ];
  addTearDown(() async {
    stop();
    for (final signals in interrupts) {
      await signals.cancel();
    }
    await process.exitCode;
  });
  final (code, output, errors) = await (
    process.exitCode,
    process.stdout.transform(systemEncoding.decoder).join(),
    process.stderr.transform(systemEncoding.decoder).join(),
  ).wait;
  return ProcessResult(process.pid, code, output, errors);
}
