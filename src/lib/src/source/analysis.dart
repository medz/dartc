// The session needs target variables and lazy resolution of runtime bodies.
// ignore_for_file: implementation_imports
import 'dart:io' as io;

import 'package:dartc/compiler_api.dart' show CompileFailure, SourceProblem;
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/analysis/session.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/file_system/overlay_file_system.dart';
import 'package:analyzer/file_system/physical_file_system.dart';
import 'package:analyzer/src/dart/analysis/analysis_context_collection.dart'
    show AnalysisContextCollectionImpl;
import 'package:analyzer/src/dart/analysis/library_context.dart'
    show LibraryContext;
import 'package:analyzer/src/dart/analysis/library_analyzer.dart'
    show LibraryAnalyzer;
import 'package:analyzer/src/dart/analysis/results.dart'
    show ResolvedUnitResultImpl;
import 'package:analyzer/src/util/performance/operation_performance.dart'
    show OperationPerformanceImpl;
import 'package:dartc_driver/dartc_driver.dart' show LibraryResolver;

import 'sdk.dart';

/// An SDK library with the resolution of its bodies captured in this session.
typedef SdkLibrary = ({
  LibraryElement element,
  List<ResolvedUnitResult> Function() read,
});

/// One analysis session per request, or per immutable source snapshot.
final class Analysis(
  final String _root,
  final SdkSources _sdk, [
  final String? _packages,
]) {
  late final AnalysisContextCollectionImpl _contexts = _start();
  late final _context = _contexts.contextFor(_root);
  late final AnalysisSession _session = _context.currentSession;
  late final _libraries = LibraryResolver(_session);

  /// What it has resolved of the SDK, by URIs.
  final _ofSdk = <String, SdkLibrary>{};

  AnalysisContextCollectionImpl _start() {
    final files = OverlayResourceProvider(PhysicalResourceProvider.INSTANCE);
    _sdk.install(files);
    // Neither comments nor the options of a project hide errors.
    final options = '${io.File(_root).parent.path}/.dartc_options.yaml';
    files.setOverlay(
      options,
      content: 'analyzer:\n  cannot-ignore: [error]\n',
      modificationStamp: 0,
    );
    return AnalysisContextCollectionImpl(
      includedPaths: [_root],
      sdkPath: _sdk.root,
      resourceProvider: files,
      optionsFile: options,
      packageConfigFile: _packages,
      declaredVariables: _sdk.environment,
      nativeTarget: true,
      loadLibraryCycle: LibraryContext.sourceCycles,
      configureAnalysisOptionsBuilder: ({required analysisOptionsBuilder}) {
        // Only errors refuse a program.
        analysisOptionsBuilder.warning = false;
      },
    );
  }

  Future<void> close() => _contexts.dispose();

  Future<List<ResolvedLibraryResult>> resolve(
    String path, {
    bool fixed = false,
  }) async {
    // A parser exception on the background queue would stop a reused session.
    if (fixed) _session.getFile(path);
    final own = await _libraries.resolve(path);
    if (own == null) {
      throw CompileFailure([
        SourceProblem(path, 1, 1, 'Not a library that can be compiled.'),
      ]);
    }
    return own;
  }

  /// Only a caller translating runtime bodies needs their linked elements.
  Future<List<SdkLibrary>> runtime(List<ResolvedLibraryResult> own) async {
    final needed = LibraryResolver.neededOfSdk(own);
    return [
      for (final uri in _sdk.libraries)
        if (needed.contains(uri) || _sdk.isRuntime(uri))
          _ofSdk[uri] ??= await _resolveOfSdk(uri),
    ];
  }

  /// Freezes the linked elements, source files, and environment before this
  /// analysis context can be reused or closed.
  Future<SdkLibrary> _resolveOfSdk(String uri) async {
    final found = await _session.getLibraryByUri(uri);
    if (found is! LibraryElementResult) throw StateError('No library $uri.');
    final driver = _context.driver;
    final source = found.element.firstFragment.source;
    final file = driver.fsState.getFileForPath(source.fullName);
    final kind = file.kind.library!;
    final performance = OperationPerformanceImpl('SDK library');
    driver.libraryContext.loadForResolution(
      targetLibrary: kind,
      performance: performance,
    );
    final element = driver.libraryContext.getLibraryElement(file.uri);
    final session = driver.currentSession;
    final analyzer = LibraryAnalyzer(
      file.analysisOptions,
      driver.declaredVariables,
      element,
      session.inheritanceManager,
      kind,
      performance: performance,
    );
    late final units = [
      for (final result in analyzer.analyze())
        ResolvedUnitResultImpl(
          session: session,
          fileState: result.file,
          unit: result.unit,
          diagnostics: result.diagnostics,
        ),
    ];
    return (element: element, read: () => units);
  }
}
