import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/session.dart';

/// The official libraries, whose declarations ours must have.
final Directory officialLibraries = Directory('../../src/sdk/std/lib').absolute;

/// Opens the analyzer on an SDK whose `dart:` libraries come from this package
/// if [ours] and it has them, and from std otherwise.
AnalysisSession openLibraries({required bool ours}) {
  final sdk = Directory.systemTemp.createTempSync('dartc_libraries_');
  final libraries = Directory('${sdk.path}/lib')..createSync();
  final std = Directory(officialLibraries.uri.resolve('.').toFilePath());
  final own = Directory('lib').absolute.path;
  for (final library in std.listSync().whereType<Directory>()) {
    final name = library.uri.pathSegments.reversed.skip(1).first;
    final replacement = Directory('$own/$name');
    Link('${libraries.path}/$name').createSync(
      ours && replacement.existsSync() ? replacement.path : library.path,
    );
  }
  File('${std.parent.path}/version').copySync('${sdk.path}/version');
  return AnalysisContextCollection(
    includedPaths: [Directory.current.path],
    sdkPath: sdk.resolveSymbolicLinksSync(),
  ).contexts.first.currentSession;
}
