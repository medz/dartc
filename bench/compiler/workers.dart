import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart' show CompilationUnit;
import 'package:analyzer/file_system/overlay_file_system.dart';
import 'package:analyzer/file_system/physical_file_system.dart';
import 'package:dartc_driver/dartc_driver.dart';

/// Scales the same two exports and both imported helpers under distinct names.
Future<List<CompilationUnit>> _resolve(String sdk, int copies) async {
  final fixture = Directory('test/driver/workers').absolute;
  final files = OverlayResourceProvider(PhysicalResourceProvider.INSTANCE);
  if (copies > 1) {
    final names = RegExp(r'\b(shifted|chosen|choose|twicePlus)\b');
    for (final file in ['exports', 'choice', 'offset']) {
      final path = '${fixture.path}/$file.dart';
      final original = File(path).readAsStringSync();
      final start = original.indexOf(
        RegExp(r'^(@Export|int )', multiLine: true),
      );
      final functions = original.substring(start);
      files.setOverlay(
        path,
        modificationStamp: 1,
        content: [
          original,
          for (var n = 1; n < copies; n++)
            functions.replaceAllMapped(names, (m) => '${m[0]}_$n'),
        ].join('\n'),
      );
    }
  }
  final path = '${fixture.path}/exports.dart';
  final contexts = AnalysisContextCollection(
    includedPaths: [path],
    sdkPath: sdk,
    resourceProvider: files,
  );
  final session = contexts.contextFor(path).currentSession;
  final library =
      await session.getResolvedLibrary(path) as ResolvedLibraryResult;
  final libraries = [library], seen = {library.element};
  for (var n = 0; n < libraries.length; n++) {
    final element = libraries[n].element;
    for (final dependency in [
      for (final part in element.fragments) ...part.importedLibraries,
      ...element.exportedLibraries,
    ]) {
      if (!dependency.isInSdk && seen.add(dependency)) {
        libraries.add(
          await session.getResolvedLibraryByElement(dependency)
              as ResolvedLibraryResult,
        );
      }
    }
  }
  final units = [
    for (final lib in libraries)
      for (final u in lib.units) u.unit,
  ];
  await contexts.dispose();
  return units;
}

/// The parent samples this process only between the two handshakes.
Future<void> main(List<String> args) async {
  final [sdk, scale, count, output] = args;
  final copies = int.parse(scale),
      workers = count == 'auto' ? null : int.parse(count);
  final units = await _resolve(sdk, copies);
  stdout.writeln('ready');
  stdin.readLineSync();
  final startRss = ProcessInfo.currentRss, previousPeak = ProcessInfo.maxRss;
  final clock = Stopwatch()..start();
  final plan = ObjectPlan(
    units,
    cExports: readUnitExports(units, NativeTypes(.macosArm64)),
  );
  final planned = clock.elapsedTicks;
  var usedWorkers = 0;
  final compilation = await plan.compile(
    simplifies: true,
    workers: workers,
    onBatch: (_, _) => usedWorkers++,
  );
  final encoded = clock.elapsedTicks;
  final bytes = plan.writeObject(compilation);
  clock.stop();
  final endPeak = ProcessInfo.maxRss, endRss = ProcessInfo.currentRss;
  double micros(int ticks) => ticks * 1e6 / clock.frequency;
  stdout.writeln(
    jsonEncode({
      'micros': micros(clock.elapsedTicks),
      'usedWorkers': usedWorkers,
      'hostCpus': Platform.numberOfProcessors,
      'planMicros': micros(planned),
      'compileMicros': micros(encoded - planned),
      'writeMicros': micros(clock.elapsedTicks - encoded),
      'startRss': startRss,
      'previousPeak': previousPeak,
      'endRss': endRss,
      'endPeak': endPeak,
    }),
  );
  stdin.readLineSync();
  if (plan.exports.length != 2 * copies ||
      compilation.fragments.length != 4 * copies) {
    throw StateError('Expected both exports and both helpers for each copy.');
  }
  File(output).writeAsBytesSync(bytes);
}
