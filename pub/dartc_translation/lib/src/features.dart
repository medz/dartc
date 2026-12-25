part of '../dartc_translation.dart';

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
      for (final import in found.removeFirst().file.imports) {
        final uri = import.library.uri;
        if (!import.isDeferred || _numbers.containsKey(uri)) continue;
        final number = _numbers[uri] = names.length;
        names.add(_unused(main.model.text(import.prefix)));
        final library = main.model.library(import.library);
        for (final part in _imported(library).difference(start)) {
          found.add(part);
          // Code of the start uses the libraries of the SDK without imports.
          if (!part.isInSdk) (_parts['${part.uri}'] ??= {}).add(number);
        }
      }
    }
  }

  /// The features that have the library which declares [id], by number, or null
  /// if it is there from the start or belongs to all that uses it.
  Set<int>? operator [](Declaration id) => _parts[id.library];

  /// The feature that the deferred [prefix] stands for.
  int of((LibraryElement, String) prefix) {
    final (library, name) = prefix;
    final import = library.file.imports.firstWhere(
      (i) => library.model.text(i.prefix) == name,
    );
    return _numbers[import.library.uri]!;
  }

  /// Files with names that differ only in case can be the same one.
  String _unused(String name) {
    final used = {for (final name in names) name.toLowerCase()};
    var result = name;
    for (var i = 2; used.contains(result.toLowerCase()); i++) {
      result = '$name-$i';
    }
    return result;
  }

  /// [library] and all that is there with it.
  static Set<LibraryElement> _imported(LibraryElement library) {
    final reached = {library}, next = [library];
    while (next.isNotEmpty) {
      final library = next.removeLast();
      for (final other in [
        for (final import in library.file.imports)
          if (!import.isDeferred) import.library,
        for (final export in library.file.exports) export.library,
      ]) {
        final found = library.model.library(other);
        if (reached.add(found)) next.add(found);
      }
    }
    return reached;
  }
}
