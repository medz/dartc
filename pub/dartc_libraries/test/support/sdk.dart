import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/session.dart';
import 'package:dartc_sources/dartc_sources.dart';

/// The official libraries of the SDK that runs the test, whose declarations
/// ours must have.
final Directory officialLibraries = _officialLibraries();

Directory _officialLibraries() {
  final sdk = File(Platform.resolvedExecutable).parent.parent;
  final expected = File('version').readAsStringSync().trim();
  final actual = File('${sdk.path}/version').readAsStringSync().trim();
  if (actual != expected) {
    throw StateError('Run this test with Dart $expected, not $actual.');
  }
  return Directory('${sdk.path}/lib');
}

/// Opens the analyzer on an SDK whose `dart:` libraries come from this package
/// if [ours] and it has them, and from the SDK otherwise.
AnalysisSession openLibraries({required bool ours}) {
  final sdk = Directory.systemTemp.createTempSync('dartc_libraries_');
  final libraries = Directory('${sdk.path}/lib')..createSync();
  // The public libraries, and what they export or name in their declarations.
  // The SDK has more, and describe() writes below its `_internal`.
  final official = {
    for (final name in [...StandardLibraries.public, '_http', 'internal'])
      name: '${officialLibraries.path}/$name',
  };
  final own = Directory('lib').absolute.path;
  for (final MapEntry(key: name, value: path) in official.entries) {
    final replacement = Directory('$own/$name');
    Link('${libraries.path}/$name')
        .createSync(ours && replacement.existsSync() ? replacement.path : path);
  }
  StandardLibraries.describe(
    {
      for (final name in official.keys)
        // dart:_internal is in internal/internal.dart.
        name == 'internal' ? '_internal' : name:
            '$name/${name.replaceFirst(RegExp('^_'), '')}.dart',
    },
    File('version').readAsStringSync(),
    (path, text) => File('${sdk.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(text),
  );
  return AnalysisContextCollection(
    includedPaths: [Directory.current.path],
    sdkPath: sdk.resolveSymbolicLinksSync(),
  ).contexts.first.currentSession;
}
