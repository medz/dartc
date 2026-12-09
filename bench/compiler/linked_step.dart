import 'dart:convert';
import 'dart:io';

import 'package:dartc_compiler/driver.dart' show sdkFor;
import 'package:dartc_compiler/source.dart';
import 'package:dartc_driver/dartc_driver.dart';

/// Times generation from resolved Dart to an object or signed executable.
Future<void> main(List<String> arguments) async {
  final object = arguments.first == '--object';
  final [input, mode, output, ...counts] = object
      ? arguments.sublist(2)
      : arguments;
  final workers = counts.isEmpty ? null : int.parse(counts.single);
  final files = readSdkFiles(
    std: Directory('src/sdk/std'),
    native: Directory('src/sdk/native'),
    heap: Directory('src/lib/src/heap'),
  );
  final program = await loadProgram(input, sdk: sdkFor(.macosArm64, files));
  final units = [
    for (final library in program.libraries)
      if (!library.element.isInSdk)
        for (final unit in library.units) unit.ast,
  ];
  final sdkUnits = {
    for (final lib in program.sdk)
      if (object || lib.element.isDartCore)
        lib.element.uri: [for (final unit in lib.units) unit.ast],
  };
  final entry = object ? null : program.main.element.entryPoint;
  final identifier = Uri.file(input).pathSegments.last;
  stdout.writeln('ready');
  stdin.readLineSync();
  final startRss = ProcessInfo.currentRss, previousPeak = ProcessInfo.maxRss;
  final clock = Stopwatch()..start();
  final plan = ObjectPlan(
    units,
    entry: entry,
    cExports: object
        ? readUnitExports(units, NativeTypes(.macosArm64))
        : const [],
    sdkUnits: (e) => sdkUnits[e.uri]!,
  );
  final simplifies = mode == 'on';
  final bytes = object
      ? plan.writeObject(
          await plan.compile(simplifies: simplifies, workers: workers),
        )
      : switch (await plan.command(
          identifier: identifier,
          namesFunctions: false,
          simplifies: simplifies,
          workers: workers,
        )) {
          SsaCommandImage(:final bytes) => bytes,
          SsaCommandFallback(:final reason) => throw StateError(reason),
        };
  clock.stop();
  final endPeak = ProcessInfo.maxRss, endRss = ProcessInfo.currentRss;
  stdout.writeln(
    jsonEncode({
      'micros': clock.elapsedTicks * 1e6 / clock.frequency,
      'startRss': startRss,
      'previousPeak': previousPeak,
      'endPeak': endPeak,
      'endRss': endRss,
    }),
  );
  stdin.readLineSync();
  if (object) _checkObject(File(arguments[1]), bytes);
  File(output).writeAsBytesSync(bytes);
}

/// Check the complete CLI artifact after the parent finishes sampling RSS.
void _checkObject(File reference, List<int> bytes) {
  final expected = reference.readAsBytesSync();
  if (expected.length != bytes.length) {
    throw StateError(
      'pub/ produced ${bytes.length} B, expected ${expected.length} B '
      'from ${reference.path}.',
    );
  }
  for (var i = 0; i < bytes.length; i++) {
    if (bytes[i] != expected[i]) {
      throw StateError('pub/ differs from ${reference.path} at byte $i.');
    }
  }
}
