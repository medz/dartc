import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc/compiler_api.dart' show CompileFailure, SourceProblem;
import 'package:dartc_analysis/dartc_analysis.dart' as analysis;
import 'package:dartc_digest/dartc_digest.dart';
import 'package:dartc_syntax/dartc_syntax.dart';

import 'cache.dart';
import 'disk.dart';
import 'packages.dart';
import 'standard.dart';

/// Where something is, as errors name it. A file of the standard library is
/// named in `package:dartc_libraries`.
typedef Position = ({String path, int line, int column});

/// A program or C library free of static errors.
final class Program._(
  /// What is known of its names and types.
  final analysis.Program tables,

  /// The entry library first, then each library it reaches that does not come
  /// with the language, the nearest first.
  final List<analysis.Library> libraries,
  final Disk _disk,
) {
  /// Reads the program or library in the file at [path].
  ///
  /// `package:` URIs mean what the package configuration file [packages] says,
  /// or else the one that `pub` wrote for the program. The environment has what
  /// is [declared].
  ///
  /// Throws [CompileFailure] with the static errors in it and in what it
  /// reaches. A package that had none before is not checked again.
  static Program load(
    String path,
    StandardLibraries standard, {
    String? packages,
    Map<String, String> declared = const {},
  }) {
    final file = File(path);
    if (!file.existsSync()) {
      throw CompileFailure([SourceProblem(path, 1, 1, 'File not found.')]);
    }
    final entry = file.resolveSymbolicLinksSync();
    final disk = Disk(
      standard,
      packages == null ? Packages.around(entry) : Packages.read(packages),
      declared,
    );
    return _Loader(disk, standard, Uri.file(entry)).load();
  }

  analysis.Library get library => libraries.first;

  Iterable<String> get paths => libraries.expand(_pathsOf);

  Iterable<String> _pathsOf(analysis.Library library) =>
      library.files.map((file) => _disk.pathOf(file.uri));

  /// The files that each library which the entry imports reaches, by its own.
  /// Those of the language are not among them.
  Map<String, List<String>> get imported => {
    for (final root in _reachedBy(library))
      if (!root.isSystem)
        _pathsOf(root).first: [..._closure(root).expand(_pathsOf)],
  };

  Position positionAt(analysis.SourceFile file, int offset) {
    final (:line, :column) = positionIn(file.tree.source, offset);
    return (path: _disk.pathOf(file.uri), line: line, column: column);
  }
}

Iterable<analysis.Library> _reachedBy(analysis.Library library) => {
  for (final other in [...library.imports, ...library.exports]) other.library,
};

/// [root], then each library that it reaches and that does not come with the
/// language, the nearest first.
List<analysis.Library> _closure(analysis.Library root) {
  final found = [root], seen = {root};
  for (var i = 0; i < found.length; i++) {
    for (final next in _reachedBy(found[i])) {
      if (!next.isSystem && seen.add(next)) found.add(next);
    }
  }
  return found;
}

final class _Loader(
  final Disk _disk,
  final StandardLibraries _standard,
  final Uri _entry,
) {
  Program load() {
    try {
      final tables = analysis.Program(
        _disk,
        _disk.nameOf(_entry),
        skipsBodies: _disk.isSystem,
      );
      final libraries = _closure(tables.libraries.root);
      // Names that several libraries give are found out here.
      tables.scopes;
      final problems = _problemsIn(tables, libraries);
      if (problems.isNotEmpty) throw CompileFailure(problems);
      return Program._(tables, List.unmodifiable(libraries), _disk);
    } on analysis.ProgramFailure catch (failure) {
      throw CompileFailure([_problem(failure)]);
    }
  }

  /// The static errors in [libraries]. The package of the program itself is
  /// always checked.
  List<SourceProblem> _problemsIn(
    analysis.Program tables,
    List<analysis.Library> libraries,
  ) {
    final checks = analysis.Checks(tables);
    final own = _packageOf(libraries.first), known = <analysis.Library>{};
    final records = <List<analysis.Library>, Uint8List>{};
    final cache = _standard.checker == null ? null : _standard.cache;
    if (cache != null) {
      final packages = <Package?, List<analysis.Library>>{};
      for (final library in libraries) {
        final package = _packageOf(library);
        if (package != own) (packages[package] ??= []).add(library);
      }
      for (final used in packages.values) {
        final record = records[used] = _recordOf(used);
        if (cache.read(cacheName(record)) != null) known.addAll(used);
      }
    }
    final problems = <(Uri, int), SourceProblem>{};
    final wrong = <analysis.Library>{};
    for (final library in libraries) {
      if (known.contains(library)) continue;
      final found = checks.failuresIn(library);
      for (final failure in found) {
        problems[(failure.source, failure.offset)] ??= _problem(failure);
      }
      if (found.isNotEmpty) wrong.add(library);
    }
    records.forEach((used, record) {
      if (!known.contains(used.first) && !used.any(wrong.contains)) {
        cache!.write(cacheName(record), record);
      }
    });
    return [...problems.values];
  }

  Package? _packageOf(analysis.Library library) =>
      _disk.packages.of(_disk.fileOf(library.uri)!);

  /// All that decides which errors the libraries [used] of a package have: the
  /// compiler, what the program declares, and the text of each library and of
  /// what it reaches. The cache holds it once there were none.
  Uint8List _recordOf(List<analysis.Library> used) {
    final reached = {for (final library in used) ..._closure(library)};
    return utf8.encode(
      [
        _standard.checker,
        for (final MapEntry(:key, :value) in _disk.declared.entries)
          '$key=$value',
        ...[
          for (final library in reached)
            for (final file in library.files)
              '${file.uri} ${library.version.major}.${library.version.minor} '
                  '${_digests[file] ??= hexOf(sha256(file.tree.source))}',
        ]..sort(),
        for (final library in used) '${library.uri}',
      ].join('\n'),
    );
  }

  final _digests = <analysis.SourceFile, String>{};

  SourceProblem _problem(analysis.ProgramFailure failure) {
    final source = _disk.read(failure.source) ?? Uint8List(0);
    final (:line, :column) = positionIn(
      source,
      failure.offset <= source.length ? failure.offset : source.length,
    );
    return SourceProblem(
      _disk.pathOf(failure.source),
      line,
      column,
      failure.message,
    );
  }
}
