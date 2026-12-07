import 'dart:convert';
import 'dart:io';

import 'package:dartc_compiler/driver.dart' show sdkFor;
import 'package:dartc_compiler/source.dart';
import 'package:dartc_driver/dartc_driver.dart';

/// Times generation from the resolved Dart program to the signed Mach-O bytes.
Future<void> main(List<String> arguments) async {
  final [input, mode, output] = arguments;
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
  final core = program.sdk.singleWhere((lib) => lib.element.isDartCore);
  final sdkUnits = {
    core.element.uri: [for (final unit in core.units) unit.ast],
  };
  final entry = program.main.element.entryPoint;
  final identifier = Uri.file(input).pathSegments.last;
  stdout.writeln('ready');
  stdin.readLineSync();
  final startRss = ProcessInfo.currentRss, previousPeak = ProcessInfo.maxRss;
  final clock = Stopwatch()..start();
  final plan = ObjectPlan(
    units,
    entry: entry,
    sdkUnits: (e) => sdkUnits[e.uri]!,
  );
  final bytes = await plan.command(
    identifier: identifier,
    namesFunctions: false,
    simplifies: mode == 'on',
  );
  clock.stop();
  final endPeak = ProcessInfo.maxRss, endRss = ProcessInfo.currentRss;
  if (bytes == null) throw StateError('pub/ could not compile $input.');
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
  File(output).writeAsBytesSync(bytes);
}
