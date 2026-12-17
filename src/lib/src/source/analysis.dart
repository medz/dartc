// Only these tell what kind of place a program is in, and can be told about the
// environment.
// ignore_for_file: implementation_imports
import 'dart:io' as io;

import 'package:dartc/compiler_api.dart' show CompileFailure, SourceProblem;
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/analysis/session.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/file_system/file_system.dart';
import 'package:analyzer/file_system/overlay_file_system.dart';
import 'package:analyzer/file_system/physical_file_system.dart';
import 'package:analyzer/src/dart/analysis/analysis_context_collection.dart'
    show AnalysisContextCollectionImpl;
import 'package:analyzer/src/dart/analysis/context_locator.dart'
    show locateContextRoots;
import 'package:analyzer/src/dart/analysis/library_context.dart'
    show LibraryContext;
import 'package:analyzer/src/dart/analysis/library_analyzer.dart'
    show LibraryAnalyzer;
import 'package:analyzer/src/dart/analysis/results.dart'
    show ResolvedUnitResultImpl;
import 'package:analyzer/src/util/performance/operation_performance.dart'
    show OperationPerformanceImpl;
import 'package:analyzer/src/workspace/basic.dart' show BasicWorkspace;
import 'package:dartc_driver/dartc_driver.dart' show LibraryResolver;

import 'sdk.dart';

/// An SDK library with the resolution of its bodies captured in this session.
typedef SdkLibrary = ({
  LibraryElement element,
  List<ResolvedUnitResult> Function() read,
});

/// The libraries of a program, of which the first has its `main`, and those of
/// the SDK that it needs.
typedef ResolvedLibraries = ({
  List<ResolvedLibraryResult> own,
  List<SdkLibrary> sdk,
});

/// An analyzer, with what it has resolved.
///
/// Programs outside packages share one, so that the SDK is resolved only once.
/// It does not see when files change, and so is for programs whose files it has
/// not read before, and is kept only after programs without errors. A program
/// resolves packages with the package configuration file [_packages], or else
/// with the one its directories hold.
final class Analysis(
  final String _root,
  final SdkSources _sdk, [
  final String? _packages,
]) {
  /// The one to be shared. Only one is kept, as each has an SDK.
  static Analysis? _kept;

  /// One for the program at [path], which can be that of others. Whoever gets
  /// it has to [keep] or to [close] it.
  factory of(String path, SdkSources sdk, String? packages) {
    final kept = _kept;
    if (kept == null ||
        kept._sdk != sdk ||
        packages != null ||
        !_isOutsidePackages(path)) {
      return Analysis(path, sdk, packages);
    }
    _kept = null;
    return kept;
  }

  late final bool _isShareable = _packages == null && _isOutsidePackages(_root);

  static bool _isOutsidePackages(String path) {
    final roots = locateContextRoots(
      includedPaths: [path],
      resourceProvider: PhysicalResourceProvider.INSTANCE,
    );
    return roots.every(
      (root) => root.packagesFile == null && root.workspace is BasicWorkspace,
    );
  }

  final _files = _Files();
  late final AnalysisContextCollectionImpl _contexts = _start();
  late final AnalysisSession _session = _contexts
      .contextFor(_root)
      .currentSession;
  late final _libraries = LibraryResolver(_session);

  /// What it has resolved of the SDK, by URIs.
  final _ofSdk = <String, SdkLibrary>{};

  AnalysisContextCollectionImpl _start() {
    _sdk.install(_files);
    // Neither comments nor the options of a project hide errors.
    final options = '${io.File(_root).parent.path}/.dartc_options.yaml';
    _files.setOverlay(
      options,
      content: 'analyzer:\n  cannot-ignore: [error]\n',
      modificationStamp: 0,
    );
    return AnalysisContextCollectionImpl(
      includedPaths: [_root],
      sdkPath: _sdk.root,
      resourceProvider: _files,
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

  /// Keeps this for programs that come later, if they can share it.
  Future<void> keep() async {
    if (!_isShareable) return close();
    final before = _kept;
    _kept = this;
    await before?.close();
  }

  Future<void> close() => _contexts.dispose();

  /// Reads an entry from a fixed checkout. A parser exception on the analyzer's
  /// background queue would stop its scheduler, so parse in this request.
  Future<ResolvedLibraries> readFixed(String path) async {
    _session.getFile(path);
    return (await _resolve(path, null))!;
  }

  /// Returns null if a previously read file could have changed.
  Future<ResolvedLibraries?> resolve(
    String path, {
    required bool runtime,
  }) async {
    final round = _files.startRound();
    if (_files.wasRead(path, before: round)) return null;
    return _resolve(path, round, runtime: runtime);
  }

  Future<ResolvedLibraries?> _resolve(
    String path,
    int? round, {
    bool runtime = true,
  }) async {
    final own = await _libraries.resolve(path);
    if (own == null) {
      throw CompileFailure([
        SourceProblem(path, 1, 1, 'Not a library that can be compiled.'),
      ]);
    }
    if (round != null) {
      for (final unit in own.expand((library) => library.units)) {
        if (_files.wasRead(unit.path, before: round)) return null;
        if (_mentionedIn(unit)
            .any((path) => _files.wasRead(path, before: round))) {
          return null;
        }
      }
    }
    if (!runtime) return (own: own, sdk: const <SdkLibrary>[]);
    final needed = LibraryResolver.neededOfSdk(own);
    return (
      own: own,
      sdk: [
        for (final uri in _sdk.libraries)
          if (needed.contains(uri) || _sdk.isRuntime(uri))
            _ofSdk[uri] ??= await _resolveOfSdk(uri),
      ],
    );
  }

  /// The files that the directives of [unit] name, which can be no part of the
  /// program as the analyzer takes them to be something else.
  static Iterable<String> _mentionedIn(ResolvedUnitResult unit) sync* {
    for (final directive in unit.unit.directives) {
      if (directive is! UriBasedDirective) continue;
      final named = [
        directive.uri,
        if (directive is NamespaceDirective)
          for (final configuration in directive.configurations)
            configuration.uri,
      ];
      for (final literal in named) {
        final uri = Uri.tryParse(literal.stringValue ?? '');
        // The SDK does not change.
        if (uri == null || uri.isScheme('dart')) continue;
        final path = unit.session.uriConverter.uriToPath(
          unit.uri.resolveUri(uri),
        );
        if (path != null) yield path;
      }
    }
  }

  /// Freezes the linked elements, source files, and environment before this
  /// analysis context can be reused or closed.
  Future<SdkLibrary> _resolveOfSdk(String uri) async {
    final found = await _session.getLibraryByUri(uri);
    if (found is! LibraryElementResult) throw StateError('No library $uri.');
    final driver = _contexts.contextFor(_root).driver;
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

/// Files that remember when the analyzer asked for them first.
///
/// It asks for more than programs have, such as for what is imported under
/// other conditions.
final class _Files() extends OverlayResourceProvider {
  this : super(PhysicalResourceProvider.INSTANCE);

  final _firstRounds = <String, int>{};
  int _round = 0;

  int startRound() => ++_round;

  bool wasRead(String path, {required int before}) =>
      (_firstRounds[path] ?? before) < before;

  @override
  File getFile(String path) {
    _firstRounds.putIfAbsent(path, () => _round);
    return super.getFile(path);
  }
}
