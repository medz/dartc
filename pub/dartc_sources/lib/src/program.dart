import 'dart:convert';
import 'dart:math';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc/compiler.dart' show CompileFailure, SourceProblem;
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
  /// is [declared]. Its traces tell lines if it [tracesLines].
  ///
  /// Throws [CompileFailure] with the static errors in it and in what it
  /// reaches. A package that had none before is not checked again. What is the
  /// same as in an [earlier] reading is not parsed again.
  static Program load(
    String path,
    StandardLibraries standard, {
    String? packages,
    Map<String, String> declared = const {},
    bool tracesLines = false,
    Earlier? earlier,
  }) {
    final file = File(path);
    if (!file.existsSync()) {
      throw CompileFailure([SourceProblem(path, 1, 1, 'no such file')]);
    }
    // What a link leads to has its packages around it. A given configuration
    // tells where they are, by links or not.
    final entry = packages == null
        ? file.resolveSymbolicLinksSync()
        : file.absolute.path;
    final disk = Disk(
      standard,
      packages == null ? Packages.around(entry) : Packages.read(packages),
      declared,
      tracesLines: tracesLines,
    );
    final loader = _Loader(
      disk,
      standard,
      Uri.file(entry),
      earlier ?? Earlier(),
    );
    return loader.load();
  }

  StandardLibraries get standard => _disk.standard;

  analysis.Library get library => libraries.first;

  Iterable<String> get paths => libraries.expand(_pathsOf);

  Iterable<String> _pathsOf(analysis.Library library) =>
      library.files.map((file) => _disk.pathOf(file.uri));

  /// The files that each library which the entry imports reaches, by its own.
  /// Those of the language are not among them.
  Map<String, List<String>> get imported => {
    for (final root in _reachedBy(library))
      if (!root.isSystem)
        _pathsOf(root).first: [
          ..._closure([root]).expand(_pathsOf),
        ],
  };

  Position positionAt(analysis.SourceFile file, int offset) {
    final (:line, :column) = file.positionOf(offset);
    return (path: _disk.pathOf(file.uri), line: line, column: column);
  }
}

Iterable<analysis.Library> _reachedBy(analysis.Library library) => {
  for (final other in [...library.imports, ...library.exports]) other.library,
};

/// The [roots], then each library that they reach and that does not come with
/// the language, the nearest first.
List<analysis.Library> _closure(List<analysis.Library> roots) {
  final found = [...roots], seen = {...roots};
  for (var i = 0; i < found.length; i++) {
    for (final next in _reachedBy(found[i])) {
      if (!next.isSystem && seen.add(next)) found.add(next);
    }
  }
  return found;
}

/// What one reading of a program leaves for the next, whether or not the
/// program had errors.
final class Earlier() {
  final _reading = analysis.Reading();
  final _digests = Map<Tree, String>.identity();

  /// What each library was read from, and those that had no errors then.
  var _trees = <Uri, List<Tree>>{};
  final _clean = <Uri>{};

  /// The files that the program was read from, or would have been if they were
  /// there. Those of the language are not among them.
  Set<String> paths = const {};
}

final class _Loader(
  final Disk _disk,
  final StandardLibraries _standard,
  final Uri _entry,
  final Earlier _earlier,
) {
  Program load() {
    final watch = Stopwatch()..start();
    void told(String part) {
      if (Platform.environment['DARTC_PARTS'] == null) return;
      stderr.writeln('  LOAD ${watch.elapsedMilliseconds} ms  $part');
      watch.reset();
    }
    try {
      final tables = analysis.Program(
        _disk,
        _disk.nameOf(_entry),
        skipsBodies: _disk.isSystem,
        reading: _earlier._reading,
      );
      final libraries = _closure([tables.libraries.root]);
      told('read');
      _earlier._reading.forgetOthers();
      // Names that several libraries give are found out here.
      tables.scopes;
      told('scopes');
      final problems = _problemsIn(tables, libraries);
      told('checked');
      if (problems.isNotEmpty) throw CompileFailure(problems);
      return Program._(tables, List.unmodifiableOf(libraries), _disk);
    } on analysis.ProgramFailure catch (failure) {
      throw CompileFailure([_problem(failure)]);
    } finally {
      final Earlier(_reading: reading, _digests: digests) = _earlier;
      _earlier.paths = {
        for (final uri in reading.asked)
          if (_disk.fileOf(uri) case final file?) file.toFilePath(),
      };
      final trees = {for (final (tree, _) in reading.trees.values) tree};
      digests.removeWhere((tree, _) => !trees.contains(tree));
    }
  }

  /// The libraries whose errors can be others than before: those that changed,
  /// and all that see another declaration. Any other one had none.
  Set<analysis.Library> _unsure(List<analysis.Library> libraries) {
    final Earlier(_trees: before, _clean: clean) = _earlier;
    final now = {
      for (final l in libraries) l.uri: [for (final f in l.files) f.tree],
    };
    final unsure = <analysis.Library>{}, next = <analysis.Library>[];
    for (final library in libraries) {
      final old = before[library.uri], own = now[library.uri]!;
      final isSame =
          old != null &&
          old.length == own.length &&
          [for (final (i, t) in own.indexed) identical(t, old[i])].every(
            (same) => same,
          );
      if (isSame && clean.contains(library.uri)) continue;
      unsure.add(library);
      if (!isSame && !_looksSame(old, own)) next.add(library);
    }
    final users = <analysis.Library, List<analysis.Library>>{};
    if (next.isNotEmpty) {
      for (final library in libraries) {
        for (final used in [...library.imports, ...library.exports]) {
          (users[used.library] ??= []).add(library);
        }
      }
    }
    final seen = {...next};
    while (next.isNotEmpty) {
      for (final user in users[next.removeLast()] ?? const <analysis.Library>[]) {
        if (!seen.add(user)) continue;
        unsure.add(user);
        next.add(user);
      }
    }
    // Those without errors come back.
    for (final library in unsure) {
      clean.remove(library.uri);
    }
    _earlier._trees = now;
    return unsure;
  }

  static bool _looksSame(List<Tree>? before, List<Tree> now) {
    if (before == null || before.length != now.length) return false;
    for (final (i, tree) in now.indexed) {
      if (identical(tree, before[i])) continue;
      final a = outlineOf(before[i].source), b = outlineOf(tree.source);
      if (a.length != b.length) return false;
      for (final MapEntry(:key, :value) in a.entries) {
        if (b[key] != value) return false;
      }
    }
    return true;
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
    final unsure = _unsure(libraries);
    for (final library in libraries) {
      if (known.contains(library) || !unsure.contains(library)) continue;
      final found = checks.failuresIn(library);
      for (final failure in found) {
        problems[(failure.source, failure.offset)] ??= _problem(failure);
      }
      if (found.isEmpty) {
        _earlier._clean.add(library.uri);
      } else {
        wrong.add(library);
      }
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
    return utf8.encode(
      [
        _standard.checker,
        for (final MapEntry(:key, :value) in _disk.declared.entries)
          '$key=$value',
        ...[
          for (final library in _closure(used))
            for (final file in library.files)
              '${file.uri} ${library.version.major}.${library.version.minor} '
                  '${_earlier._digests[file.tree] ??= fingerprintOf(file.tree.source)}',
        ]..sort(),
        for (final library in used) '${library.uri}',
      ].join('\n'),
    );
  }

  SourceProblem _problem(analysis.ProgramFailure failure) {
    final path = _disk.pathOf(failure.source), message = failure.message;
    final source = _disk.read(failure.source);
    if (source == null) return SourceProblem(path, 1, 1, message);
    final start = min(failure.offset, source.length);
    final (:line, :column) = positionIn(source, start);
    final end = Parser(Names()).endOf(
      source,
      start,
      node: failure.node,
      version: _disk.versionOf(failure.source),
    );
    final text = utf8
        .decode(source, allowMalformed: true)
        .split('\n')[line - 1];
    final last = positionIn(source, end);
    return SourceProblem(
      path,
      line,
      column,
      message,
      text: text.trimRight(),
      length: max(
        1,
        (last.line == line ? last.column : text.length + 1) - column,
      ),
    );
  }
}
