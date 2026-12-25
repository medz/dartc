import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/analysis/session.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:dartc_sources/dartc_sources.dart';

/// Opens the analyzer on this package with its `dart:` libraries.
AnalysisSession openLibraries() {
  final sdk = Directory.systemTemp.createTempSync('dartc_libraries_');
  Link('${sdk.path}/lib/dartc')
      .createSync(Directory('lib').absolute.path, recursive: true);
  StandardLibraries.describe(
    {
      for (final name in StandardLibraries.public)
        name: 'dartc/$name/$name.dart',
    },
    (path, text) => File('${sdk.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(text),
  );
  return openSdk(sdk.resolveSymbolicLinksSync());
}

/// Opens the analyzer on this package with the libraries of the Dart SDK at
/// [path].
AnalysisSession openSdk(String path) => AnalysisContextCollection(
  includedPaths: [Directory.current.path],
  sdkPath: Directory(path).absolute.path,
).contexts.first.currentSession;

extension Libraries on AnalysisSession {
  /// Our dart:[name].
  Future<LibraryElement> standard(String name) async =>
      (await getLibraryByUri('dart:$name') as LibraryElementResult).element;
}
