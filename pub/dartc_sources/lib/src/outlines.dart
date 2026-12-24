// Only the analyzer's own loader of library cycles can take what it linked
// before, and only its own parts can write that.
// ignore_for_file: implementation_imports
import 'dart:typed_data';

import 'package:analyzer/src/binary/binary_reader.dart';
import 'package:analyzer/src/binary/binary_writer.dart';
import 'package:analyzer/src/dart/analysis/file_state.dart';
import 'package:analyzer/src/dart/analysis/library_context.dart';
import 'package:analyzer/src/dart/analysis/library_graph.dart';
import 'package:analyzer/src/dart/analysis/unlinked_data.dart';
import 'package:analyzer/src/summary2/bundle_reader.dart';
import 'package:analyzer/src/summary2/bundle_writer.dart';

import 'cache.dart';
import 'standard.dart';

/// Loads the outlines of the `dart:` libraries from [cache], and writes those
/// there that it has to link from source.
///
/// The outline of a cycle, which is libraries that import each other, holds of
/// each file what the analyzer reads before it links, and then the linked
/// elements. The compiler knows its name since it was built, so it must not
/// depend on who links.
LibraryCycleLoader cachedOutlines(StandardLibraries standard, Cache cache) {
  final outlines = <String, _Outline?>{};
  _Outline? kept(String? file) => switch (standard.outlines[file]) {
    final name? => outlines.putIfAbsent(
      name,
      () => switch (cache.read(name)) {
        final bytes? => _Outline(bytes),
        null => null,
      },
    ),
    null => null,
  };
  return (
    load: (context, cycle, performance) {
      final file = StandardLibraries.nameOf(cycle.libraries.first.file.path);
      if (kept(file) case final outline?) return outline.addTo(context);
      final name = standard.outlines[file];
      if (name == null) {
        return LibraryContext.sourceCycles.load(context, cycle, performance);
      }
      LibraryContext.sourceCycles.load(context, cycle, performance);
      // Only now, when nothing holds the syntax trees any more.
      final bytes = outlineOf(context, cycle);
      assert(
        cacheName(bytes) == name,
        'The outline of $file depends on who links it.',
      );
      cache.write(name, bytes);
    },
    loadUnit: (file, previous, performance) {
      final path = StandardLibraries.nameOf(file.path);
      return kept(path)?.units[path] ??
          FileState.sourceUnit(
            file,
            previous,
            performance,
            signature: path == null ? null : _noSignature,
          );
    },
    storesBytes: false,
  );
}

/// The outline of [cycle], which is linked into [context].
Uint8List outlineOf(LibraryContext context, LibraryCycle cycle) {
  final elements = BundleWriter();
  for (final library in cycle.libraries) {
    elements.writeLibraryElement(
      context.elementFactory.libraryOfUri2(library.file.uri),
    );
  }
  final files = [for (final library in cycle.libraries) ...library.files];
  final writer = BinaryWriter()..writeUint30(files.length);
  for (final file in files) {
    writer.writeStringUtf8(StandardLibraries.nameOf(file.path)!);
    _withoutPlaces(file.unlinked2).write(writer);
  }
  writer.writeUint8List(elements.finish().resolutionBytes);
  return writer.takeBytes();
}

/// What stands for a file of the `dart:` libraries, linked or from the cache.
/// The compiler itself tells which those are.
final _noSignature = Uint8List(0);

/// [unit] without offsets, which its text tells once a body of it is
/// resolved, and without what only an analysis that watches files reads.
UnlinkedUnit _withoutPlaces(UnlinkedUnit unit) => UnlinkedUnit(
  apiSignature: _noSignature,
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

final class _Outline._(
  final Uint8List _elements,

  /// What the analyzer reads of each file before it links.
  final Map<String, AnalysisDriverUnlinkedUnit> units,
) {
  factory(Uint8List bytes) {
    final reader = BinaryReader(bytes);
    final units = {
      for (var i = reader.readUint30(); i > 0; i--)
        reader.readStringUtf8(): AnalysisDriverUnlinkedUnit(
          definedClassMemberNames: const {},
          definedTopLevelNames: const {},
          referencedNames: const {},
          subtypedNames: const {},
          unit: UnlinkedUnit.read(reader),
        ),
    };
    return _Outline._(reader.readUint8List(), units);
  }

  void addTo(LibraryContext context) => context.elementFactory.addBundle(
    BundleReader(
      elementFactory: context.elementFactory,
      resolutionBytes: _elements,
      unitsInformativeBytes: const {},
      libraryManifests: const {},
    ),
  );
}
