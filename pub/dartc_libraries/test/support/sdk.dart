import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/session.dart';
import 'package:dartc_sources/dartc_sources.dart';

/// The official libraries, whose declarations ours must have.
final Directory officialLibraries = Directory('../../std/lib').absolute;

/// Opens the analyzer on an SDK whose `dart:` libraries come from this package
/// if [ours] and it has them, and from std otherwise.
AnalysisSession openLibraries({required bool ours}) {
  final sdk = Directory.systemTemp.createTempSync('dartc_libraries_');
  final libraries = Directory('${sdk.path}/lib')..createSync();
  final std = {
    for (final library in officialLibraries.listSync().whereType<Directory>())
      library.uri.pathSegments.reversed.skip(1).first: library.path,
  };
  final own = Directory('lib').absolute.path;
  for (final MapEntry(key: name, value: path) in std.entries) {
    final replacement = Directory('$own/$name');
    Link('${libraries.path}/$name')
        .createSync(ours && replacement.existsSync() ? replacement.path : path);
  }
  StandardLibraries.describe(
    {
      for (final name in std.keys)
        // dart:_internal is in internal/internal.dart.
        name == 'internal' ? '_internal' : name:
            '$name/${name.replaceFirst(RegExp('^_'), '')}.dart',
    },
    File('${officialLibraries.parent.path}/version').readAsStringSync(),
    (path, text) => File('${sdk.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(text),
  );
  return AnalysisContextCollection(
    includedPaths: [Directory.current.path],
    sdkPath: sdk.resolveSymbolicLinksSync(),
  ).contexts.first.currentSession;
}
