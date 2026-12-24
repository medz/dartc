// The analyzer's public sessions choose the target, the options and the
// caches themselves, so this file builds one from the parts.
// ignore_for_file: implementation_imports
import 'dart:async';
import 'dart:io' as io;

import 'package:analyzer/dart/analysis/declared_variables.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/analysis/utilities.dart' show parseString;
import 'package:analyzer/dart/ast/ast.dart' show CompilationUnit;
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/diagnostic/diagnostic.dart' show Severity;
import 'package:analyzer/error/error.dart' show DiagnosticSeverity;
import 'package:analyzer/file_system/overlay_file_system.dart';
import 'package:analyzer/file_system/physical_file_system.dart';
import 'package:analyzer/src/analysis_options/analysis_options.dart'
    show AnalysisOptionsBuilder;
import 'package:analyzer/src/context/packages.dart';
import 'package:analyzer/src/dart/analysis/analysis_options_map.dart';
import 'package:analyzer/src/dart/analysis/byte_store.dart';
import 'package:analyzer/src/dart/analysis/driver.dart';
import 'package:analyzer/src/dart/analysis/file_content_cache.dart';
import 'package:analyzer/src/dart/analysis/file_state.dart' show FileState;
import 'package:analyzer/src/dart/analysis/library_context.dart';
import 'package:analyzer/src/dart/analysis/performance_logger.dart';
import 'package:analyzer/src/dart/element/element.dart'
    show LibraryFragmentImpl;
import 'package:analyzer/src/dart/sdk/sdk.dart';
import 'package:analyzer/src/diagnostic/diagnostic_code_values.dart'
    show diagnosticCodeValues;
import 'package:analyzer/src/file_system/file_system.dart'
    show ResourceUriResolver;
import 'package:analyzer/src/generated/source.dart'
    show DartUriResolver, SourceFactory;
import 'package:analyzer/src/source/package_map_resolver.dart';
import 'package:analyzer/src/summary2/informative_data.dart'
    show InformativeDataApplier;
import 'package:dartc/compiler_api.dart' show CompileFailure, SourceProblem;

import 'cache.dart';
import 'outlines.dart';
import 'standard.dart';

/// A program or C library free of static errors.
final class Program._(
  /// The entry library first, then each library it reaches outside the SDK.
  final List<ResolvedLibraryResult> libraries,
  final Sources _sources,
) {
  /// Loads the file at [path] alone, as [Sources.load] does.
  static Future<Program> load(
    String path,
    StandardLibraries standard, {
    String? packages,
    Map<String, String> declared = const {},
  }) async {
    final file = io.File(path);
    if (!file.existsSync()) {
      throw CompileFailure([SourceProblem(path, 1, 1, 'File not found.')]);
    }
    final entry = file.resolveSymbolicLinksSync();
    return Sources(
      entry,
      standard,
      packages: packages,
      declared: declared,
    ).load(entry);
  }

  /// Ends the analysis that [load] began. Nothing may read from this program
  /// any more. The analyzer waits for timers, which would keep all of it for
  /// as long as the rest of a compilation leaves them no time.
  Future<void> close() => _sources._driver.dispose2();

  LibraryElement get library => libraries.first.element;

  /// The files of the libraries, each parsed and resolved.
  Iterable<CompilationUnit> get units =>
      libraries.expand((library) => library.units.map((unit) => unit.unit));

  Iterable<String> get paths =>
      libraries.expand((library) => library.units.map((unit) => unit.path));

  /// The files that each library which the entry imports reaches outside the
  /// SDK, by its own.
  Map<String, List<String>> get imported {
    final own = {for (final result in libraries) result.element: result};
    return {
      for (final root in _reachedBy(library).where(own.containsKey))
        root.firstFragment.source.fullName: [
          for (final reached in _closure([root], own.containsKey))
            for (final unit in own[reached]!.units) unit.path,
        ],
    };
  }

  /// The libraries below [libraries] that `pub/` compiles too, and how to
  /// resolve the files of one. Another `dart:` library has declarations only.
  late final standard = (
    libraries: _standard(),
    read: (LibraryElement library) async => [
      for (final unit in (await _sources._reach(library)).units) unit.unit,
    ],
  );

  Set<LibraryElement> _standard() => {
    for (final library in _closure([
      for (final result in libraries) result.element,
    ], (_) => true))
      if (library.firstFragment.source.fullName.startsWith(
        StandardLibraries.sources,
      ))
        library,
  };
}

/// [roots] and every library that they reach through those that [follows].
Set<LibraryElement> _closure(
  Iterable<LibraryElement> roots,
  bool Function(LibraryElement) follows,
) {
  final seen = {...roots};
  final pending = [...seen];
  while (pending.isNotEmpty) {
    pending.addAll(
      _reachedBy(pending.removeLast()).where(follows).where(seen.add),
    );
  }
  return seen;
}

Iterable<LibraryElement> _reachedBy(LibraryElement library) => [
  for (final fragment in library.fragments) ...fragment.importedLibraries,
  ...library.exportedLibraries,
];

/// The files around `root`, a file or directory, taken as they are at the
/// first use of each. Programs loaded from here share what they import.
///
/// `package:` URIs mean what the package configuration file `packages` says,
/// or else the one that `pub` wrote for `root`.
final class Sources(
  String root,
  StandardLibraries standard, {
  String? packages,
  Map<String, String> declared = const {},
}) {
  final AnalysisDriver _driver = _start(root, standard, packages, declared);
  final _imports = <LibraryElement, ResolvedLibraryResult>{};

  static AnalysisDriver _start(
    String root,
    StandardLibraries standard,
    String? packages,
    Map<String, String> declared, {
    LibraryCycleLoader? loader,
  }) {
    final files = OverlayResourceProvider(PhysicalResourceProvider.INSTANCE);
    standard.install(
      (path, text) =>
          files.setOverlay(path, content: text, modificationStamp: 0),
    );
    final known = packages == null
        ? findPackagesFrom(files, files.getFile(root))
        : parsePackageConfigJsonFile(files, files.getFile(packages));
    final log = PerformanceLog(null);
    final scheduler = AnalysisDriverScheduler(log)..start();
    unawaited(scheduler.events.drain<void>());
    final driver = AnalysisDriver(
      scheduler: scheduler,
      logger: log,
      resourceProvider: files,
      byteStore: MemoryByteStore(),
      sourceFactory: SourceFactory([
        DartUriResolver(
          FolderBasedDartSdk(files, files.getFolder(StandardLibraries.place)),
        ),
        PackageMapUriResolver(files, {
          for (final package in known.packages) package.name: package.libFolder,
          'dartc_libraries': files.getFolder(StandardLibraries.sources),
        }),
        ResourceUriResolver(files),
      ]),
      packages: known,
      withFineDependencies: false,
      loadLibraryCycle: loader ?? _loader(standard),
      fileContentCache: _Contents(standard, FileContentCache.ephemeral(files)),
      analysisOptionsMap: AnalysisOptionsMap.forSharedOptions(_options.build()),
      declaredVariables: DeclaredVariables.fromMap(
        StandardLibraries.environment(declared),
        nativeTarget: true,
      ),
      shouldReportInconsistentAnalysisException: false,
    );
    // The caller of [load] receives each exception.
    unawaited(driver.exceptions.drain<void>());
    return driver;
  }

  static LibraryCycleLoader _loader(StandardLibraries standard) =>
      switch (standard.cache) {
        final cache? => cachedOutlines(standard, cache),
        null => LibraryContext.sourceCycles,
      };

  /// Only errors refuse a program, and a comment never hides one.
  static AnalysisOptionsBuilder get _options => AnalysisOptionsBuilder()
    ..warning = false
    ..unignorableDiagnosticCodeNames = {
      for (final code in diagnosticCodeValues)
        if (code.severity == DiagnosticSeverity.ERROR) code.lowerCaseName,
    };

  /// Resolves the program or library in the file at the absolute [path],
  /// which names no symbolic link.
  ///
  /// Throws [CompileFailure] with all static errors in it and in what it
  /// reaches outside the SDK.
  Future<Program> load(String path) async {
    // Only here does an exception of the parser reach the caller. On the
    // driver's queue it would end the session.
    _driver.currentSession.getFile(path);
    final result = await _driver.currentSession.getResolvedLibrary(path);
    if (result is! ResolvedLibraryResult) {
      throw CompileFailure([
        SourceProblem(path, 1, 1, 'Not a library that can be compiled.'),
      ]);
    }
    final libraries = await _reachedFrom(result);
    final problems = [
      for (final library in libraries)
        for (final unit in library.units)
          for (final diagnostic in unit.diagnostics)
            if (diagnostic.severity == Severity.error)
              _problem(unit, diagnostic.offset, diagnostic.message),
    ];
    if (problems.isNotEmpty) throw CompileFailure(problems);
    return Program._(List.unmodifiable(libraries), this);
  }

  Future<List<ResolvedLibraryResult>> _reachedFrom(
    ResolvedLibraryResult entry,
  ) async {
    final found = [entry];
    final seen = {entry.element};
    for (var i = 0; i < found.length; i++) {
      final library = found[i].element;
      for (final next in _reachedBy(library)) {
        if (!next.isInSdk && seen.add(next)) {
          found.add(await _reach(next));
        }
      }
    }
    return found;
  }

  Future<ResolvedLibraryResult> _reach(LibraryElement library) async =>
      _imports[library] ??= await _resolve(library);

  Future<ResolvedLibraryResult> _resolve(LibraryElement library) async {
    final result = await _driver.currentSession.getResolvedLibraryByElement(
      library,
    );
    if (result is! ResolvedLibraryResult) {
      throw StateError('Unresolved library ${library.uri}.');
    }
    // One from the cache has no lines until its text is parsed.
    for (final ResolvedUnitResult(:unit) in result.units) {
      (unit.declaredFragment! as LibraryFragmentImpl).lineInfo = unit.lineInfo;
    }
    return result;
  }

  static SourceProblem _problem(
    ResolvedUnitResult unit,
    int offset,
    String message,
  ) {
    final at = unit.lineInfo.getLocation(offset);
    return SourceProblem(unit.path, at.lineNumber, at.columnNumber, message);
  }
}

/// What the cache of a compiler with [standard] inside calls the outline of
/// each file.
Future<Map<String, String>> linkOutlines(StandardLibraries standard) async {
  final outlines = <String, String>{};
  await linkStandard(standard, (
    load: (context, cycle, performance) {
      LibraryContext.sourceCycles.load(context, cycle, performance);
      final name = cacheName(outlineOf(context, cycle));
      for (final library in cycle.libraries) {
        for (final file in library.files) {
          outlines[StandardLibraries.nameOf(file.path)!] = name;
        }
      }
    },
    loadUnit: FileState.sourceUnit,
    storesBytes: false,
  ));
  return outlines;
}

/// Links every library of [standard] with [loader].
Future<void> linkStandard(
  StandardLibraries standard,
  LibraryCycleLoader loader,
) async {
  final driver = Sources._start(
    StandardLibraries.sources,
    standard,
    null,
    const {},
    loader: loader,
  );
  for (final name in standard.names) {
    final result = await driver.currentSession.getLibraryByUri('dart:$name');
    if (result is! LibraryElementResult) throw StateError('No dart:$name.');
  }
  await driver.dispose2();
}

/// Where the name of [element] is.
({String path, int line, int column}) placeOf(ExecutableElement element) {
  final fragment = element.firstFragment;
  final unit = fragment.libraryFragment as LibraryFragmentImpl;
  final path = unit.source.fullName;
  // One from the cache has no offsets until somebody asks.
  if (unit.codeOffset == null) {
    InformativeDataApplier().applyFromUnit(
      unit,
      parseString(content: unit.source.contents.data).unit,
    );
  }
  final at = unit.lineInfo.getLocation(fragment.nameOffset ?? fragment.offset);
  return (path: path, line: at.lineNumber, column: at.columnNumber);
}

/// The contents of files. Those of [_standard] never change, so they need no
/// digest.
final class _Contents(
  final StandardLibraries _standard,
  final FileContentCache _files,
) implements FileContentCache {
  @override
  FileContent get(String path) =>
      switch (_standard.files[StandardLibraries.nameOf(path)]) {
        final text? => _StandardContent(path, text),
        null => _files.get(path),
      };

  @override
  void invalidate(String path) => _files.invalidate(path);

  @override
  void invalidateAll() => _files.invalidateAll();
}

final class _StandardContent(
  @override final String path,
  @override final String content,
) implements FileContent {
  @override
  String get contentHash => path;

  @override
  bool get exists => true;
}
