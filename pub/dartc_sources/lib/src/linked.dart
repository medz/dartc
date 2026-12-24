// Only the analyzer's own cycle loader can take libraries that it linked
// before, and only its own parts can write them.
// ignore_for_file: implementation_imports
import 'dart:convert';
import 'dart:io' show ZLibCodec;
import 'dart:typed_data';

import 'package:analyzer/src/binary/binary_reader.dart';
import 'package:analyzer/src/binary/binary_writer.dart';
import 'package:analyzer/src/dart/analysis/file_state.dart';
import 'package:analyzer/src/dart/analysis/library_context.dart';
import 'package:analyzer/src/dart/analysis/library_graph.dart';
import 'package:analyzer/src/dart/analysis/unlinked_data.dart';
import 'package:analyzer/src/summary2/bundle_reader.dart';
import 'package:analyzer/src/summary2/link.dart';
import 'package:analyzer/src/util/performance/operation_performance.dart';

import 'standard.dart';

/// The outlines of the `dart:` libraries, linked when the compiler was built.
///
/// Each value holds a cycle of libraries that import each other: the linked
/// elements, and for each file what the analyzer reads before it links. The
/// key names its first library. Names are paths below [StandardLibraries.sources],
/// so that a compiler built elsewhere can read them.
final class LinkedLibraries(
  /// The version of the language that the libraries are for.
  final String version,
  final Map<String, String> cycles,

  /// The key of the cycle of each file.
  final Map<String, String> files,
) {
  final _opened = <String, _Cycle>{};

  _Cycle? _cycleOf(String? name) => switch (files[name]) {
    final key? => _opened[key] ??= _Cycle.read(
      ZLibCodec().decode(latin1.encode(cycles[key]!)),
    ),
    null => null,
  };

  /// Whether this holds the file at [path], so that its text is not needed to
  /// know its declarations.
  bool holds(String path) => files.containsKey(StandardLibraries.nameOf(path));

  /// Loads what this holds and links the rest from source.
  late final LibraryCycleLoader loader = (
    load: _load,
    loadUnit: (file, previous, performance) {
      final name = StandardLibraries.nameOf(file.path);
      return _cycleOf(name)?.unit(name!) ??
          FileState.sourceUnit(file, previous, performance);
    },
    storesBytes: false,
  );

  void _load(
    LibraryContext context,
    LibraryCycle cycle,
    OperationPerformanceImpl performance,
  ) {
    final linked = _cycleOf(
      StandardLibraries.nameOf(cycle.libraries.first.file.path),
    );
    if (linked == null) {
      return LibraryContext.sourceCycles.load(context, cycle, performance);
    }
    _add(context, cycle, linked.elements);
  }
}

void _add(LibraryContext context, LibraryCycle cycle, Uint8List elements) =>
    context.elementFactory.addBundle(
      BundleReader(
        elementFactory: context.elementFactory,
        resolutionBytes: elements,
        unitsInformativeBytes: const {},
        libraryManifests: const {},
      ),
    );

final class _Cycle(
  final Uint8List elements,
  final Map<String, Uint8List> units,
) {
  factory read(List<int> bytes) {
    final reader = BinaryReader(
      bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
    );
    return _Cycle(reader.readUint8List(), {
      for (var i = reader.readUint30(); i > 0; i--)
        reader.readStringUtf8(): reader.readUint8List(),
    });
  }

  AnalysisDriverUnlinkedUnit? unit(String name) => switch (units[name]) {
    final bytes? => AnalysisDriverUnlinkedUnit(
      definedClassMemberNames: const {},
      definedTopLevelNames: const {},
      referencedNames: const {},
      subtypedNames: const {},
      unit: UnlinkedUnit.read(BinaryReader(bytes)),
    ),
    null => null,
  };
}

/// [unit] without what only an analysis that watches files reads, and without
/// offsets, which its text tells once a body of it is resolved.
UnlinkedUnit _slim(UnlinkedUnit unit) => UnlinkedUnit(
  apiSignature: Uint8List(0),
  exports: unit.exports,
  hasDartCoreImport: unit.hasDartCoreImport,
  imports: unit.imports,
  informativeBytes: Uint8List(0),
  isDartCore: unit.isDartCore,
  libraryDirective: unit.libraryDirective,
  lineStarts: Uint32List(1),
  parts: unit.parts,
  partOfNameDirective: unit.partOfNameDirective,
  partOfUriDirective: unit.partOfUriDirective,
  topLevelDeclarations: const {},
  dartdocTemplates: const [],
);

/// Keeps each cycle that an analysis links.
final class LinkRecorder(final String _version) {
  final _cycles = <String, String>{};
  final _files = <String, String>{};

  LinkedLibraries get linked => LinkedLibraries(_version, _cycles, _files);

  late final LibraryCycleLoader loader = (
    load: _link,
    loadUnit: FileState.cachedUnit,
    storesBytes: false,
  );

  void _link(
    LibraryContext context,
    LibraryCycle cycle,
    OperationPerformanceImpl performance,
  ) {
    final linker = Linker(
      elementFactory: context.elementFactory,
      apiSignature: cycle.nonTransitiveApiSignature,
    )..link(performance: performance, inputLibraries: cycle.libraries);
    final key = StandardLibraries.nameOf(cycle.libraries.first.file.path)!;
    final files = [for (final library in cycle.libraries) ...library.files];
    final writer = BinaryWriter()
      ..writeUint8List(linker.resolutionBytes)
      ..writeUint30(files.length);
    for (final file in files) {
      final name = StandardLibraries.nameOf(file.path)!;
      final unit = BinaryWriter();
      _slim(file.unlinked2).write(unit);
      writer
        ..writeStringUtf8(name)
        ..writeUint8List(unit.takeBytes());
      _files[name] = key;
    }
    final bytes = writer.takeBytes();
    _cycles[key] = latin1.decode(ZLibCodec(level: 9).encode(bytes));
    // What was linked refers to the parsed files, so later cycles read this one
    // as a compiler will.
    context.elementFactory.removeLibraries(cycle.libraryUris);
    _add(context, cycle, linker.resolutionBytes);
  }
}
