part of '../dartc_frontend.dart';

/// The parts of a program that it loads while it runs: one for each library
/// that some import defers, with all that this library needs and the start of
/// the program does not.
final class Features(LibraryElement main) {
  /// The name of each feature: the prefix of its first import. A number
  /// follows where that is the name of another one already.
  final names = <String>[];

  final _numbers = <Uri, int>{};
  final _parts = <String, Set<int>>{};

  this {
    final start = _imported(main), found = Queue.of(start);
    while (found.isNotEmpty) {
      for (final import in _imports(found.removeFirst())) {
        final library = import.importedLibrary;
        if (import.prefix case PrefixFragment(isDeferred: true, :final name?)
            when library != null && !_numbers.containsKey(library.uri)) {
          final number = _numbers[library.uri] = names.length;
          names.add(_unused(name));
          for (final part in _imported(library).difference(start)) {
            found.add(part);
            // Code of the start uses the libraries of the SDK without imports.
            if (!part.isInSdk) (_parts['${part.uri}'] ??= {}).add(number);
          }
        }
      }
    }
  }

  /// The features that have the library which declares [id], by number, or null
  /// if it is there from the start or belongs to all that uses it.
  Set<int>? operator [](Declaration id) => _parts[id.library];

  /// The feature that the deferred [prefix] stands for.
  int of(PrefixElement prefix) =>
      _numbers[prefix.imports.first.importedLibrary!.uri]!;

  /// Files with names that differ only in case can be the same one.
  String _unused(String name) {
    final used = {for (final name in names) name.toLowerCase()};
    var result = name;
    for (var i = 2; used.contains(result.toLowerCase()); i++) {
      result = '$name-$i';
    }
    return result;
  }

  static Iterable<LibraryImport> _imports(LibraryElement library) =>
      library.fragments.expand((f) => f.libraryImports);

  /// [library] and all that is there with it.
  static Set<LibraryElement> _imported(LibraryElement library) {
    final reached = {library}, next = [library];
    while (next.isNotEmpty) {
      final library = next.removeLast();
      for (final other in [
        for (final import in _imports(library))
          if (!(import.prefix?.isDeferred ?? false)) import.importedLibrary,
        for (final fragment in library.fragments)
          for (final export in fragment.libraryExports) export.exportedLibrary,
      ]) {
        if (other != null && reached.add(other)) next.add(other);
      }
    }
    return reached;
  }
}
