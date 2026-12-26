import 'package:dartc_syntax/dartc_syntax.dart';

import 'declarations.dart';
import 'ids.dart';
import 'libraries.dart';
import 'tables.dart';

/// What the names outside of classes mean in each library.
/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L20084-L20870)
final class Scopes(final Names _names, final Declarations _declarations) {
  this {
    _export();
  }

  /// What each library gives to those that import it, by its index and the
  /// key of the name, and the same in order.
  final _given = PairTable();
  late final List<List<DeclarationId>> _givenInOrder = [
    for (final _ in _declarations.libraries) [],
  ];

  /// The meanings that were looked up, with 1 added, by [SourceFile.scope] and
  /// key.
  final _known = PairTable();

  void _export() {
    final libraries = _declarations.libraries;
    final exporters = [for (final _ in libraries) <(Library, Import)>[]];
    for (final library in libraries) {
      for (final export in library.exports) {
        exporters[export.library.index].add((library, export));
      }
    }
    void give(Library library, DeclarationId id, Slot slot, [Import? export]) {
      final name = _declarations.name(id);
      final key = _declarations.keyOf(name, library, slot);
      final other = _given.of(library.index, key);
      if (other == id.index) return;
      // What a library declares hides what it exports of others.
      final own = _declarations.find(library.id, key);
      if (own != .none && own != id) return;
      if (other != 0) {
        final text = _names.text(name);
        export!.file.failAt(
          export.node,
          "'$text' is exported from two libraries",
        );
      }
      _given.set(library.index, key, id.index);
      if (slot == .get ||
          _declarations.find(
                _declarations.ownerOf(id),
                _declarations.keyOf(name, library, .get),
              ) !=
              id) {
        _givenInOrder[library.index].add(id);
      }
      for (final (exporter, export) in exporters[library.index]) {
        if (export.gives(name)) give(exporter, id, slot, export);
      }
    }

    for (final library in libraries) {
      _eachIn(library, (id, slot) {
        if (!_names.isPrivate(_declarations.name(id))) give(library, id, slot);
      });
    }
  }

  /// What an import of [library] can give, in order.
  Iterable<DeclarationId> givenBy(Library library) =>
      _givenInOrder[library.index];

  void _eachIn(Library library, void Function(DeclarationId, Slot) see) {
    final end = _declarations.endOf(library.id);
    var id = DeclarationId(library.id.index + 1);
    while (id.index < end) {
      final name = _declarations.name(id);
      if (name != .none) {
        for (final slot in const [Slot.get, Slot.set]) {
          final key = _declarations.keyOf(name, library, slot);
          if (_declarations.find(library.id, key) == id) see(id, slot);
        }
      }
      id = DeclarationId(_declarations.endOf(id));
    }
  }

  /// What [name] means in [file] outside of classes.
  /// If that is not clear, the place [at] is the one that fails.
  DeclarationId find(
    SourceFile file,
    NameId name, {
    Slot slot = .get,
    (SourceFile, Node)? at,
  }) {
    final library = file.library, scope = file.scope.index;
    final key = _declarations.keyOf(name, library, slot);
    final known = _known.of(scope, key);
    if (known != 0) return DeclarationId(known - 1);
    var found = _declarations.find(library.id, key);
    if (found == .none) found = findIn(file, .none, name, slot: slot, at: at);
    _known.set(scope, key, found.index + 1);
    return found;
  }

  /// What [name] means in [file] behind the [prefix] of some imports. What a
  /// part imports hides what the source around it does.
  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/future-releases/parts-with-imports/feature-specification.md#L207-L306)
  DeclarationId findIn(
    SourceFile file,
    NameId prefix,
    NameId name, {
    Slot slot = .get,
    (SourceFile, Node)? at,
  }) {
    if (_names.isPrivate(name)) return .none;
    SourceFile? above(SourceFile? file) => file == null || prefix == .none
        ? file?.scope
        : prefixIn(file, prefix, at: at);
    final nearest = above(file);
    for (var from = nearest; from != null; from = above(from.parent)) {
      // A prefix hides what else has its name, and one of a deferred import
      // has nothing in common with the same one of another file.
      if (prefix == .none && from.hasPrefix(name)) break;
      final isDeferred = from.defers(prefix);
      if (isDeferred && from != nearest) break;
      final found = _importedIn(from, prefix, name, slot, at);
      if (found != .none || from.parent == null || isDeferred) return found;
      final other = slot == .get ? Slot.set : Slot.get;
      if (_importedIn(from, prefix, name, other, at) != .none) break;
    }
    return .none;
  }

  /// The source with the imports that [name] is the prefix of in [file], if it
  /// is one.
  SourceFile? prefixIn(SourceFile file, NameId name, {(SourceFile, Node)? at}) {
    for (SourceFile? from = file.scope; from != null;) {
      if (from.hasPrefix(name)) return from;
      final parent = from.parent;
      if (parent == null) break;
      if (_importedIn(from, .none, name, .get, at) != .none) break;
      if (_importedIn(from, .none, name, .set, at) != .none) break;
      from = parent.scope;
    }
    return null;
  }

  /// Of two meanings, one that does not come with the language wins.
  DeclarationId _importedIn(
    SourceFile from,
    NameId prefix,
    NameId name,
    Slot slot,
    (SourceFile, Node)? at,
  ) {
    final key = _declarations.keyOf(name, from.library, slot);
    var found = DeclarationId.none;
    for (final import in from.imports) {
      if (import.prefix != prefix || !import.gives(name)) continue;
      final next = DeclarationId(_given.of(import.library.index, key));
      if (next == .none || next == found) continue;
      if (found != .none) {
        final isSystem = _declarations.libraryOf(next).isSystem;
        if (isSystem == _declarations.libraryOf(found).isSystem) {
          final text = _names.text(name);
          final (file, node) = at ?? (from, Node.none);
          file.failAt(node, "'$text' is imported from two libraries");
        }
        if (isSystem) continue;
      }
      found = next;
    }
    return found;
  }

  /// The extensions that can be used in [file] without their names, once each.
  Set<DeclarationId> extensionsIn(SourceFile file) => {
    for (
      var id = DeclarationId(file.library.id.index + 1);
      id.index < _declarations.endOf(file.library.id);
      id = DeclarationId(_declarations.endOf(id))
    )
      if (_declarations.kind(id) == .extension) id,
    for (SourceFile? from = file; from != null; from = from.parent)
      for (final import in from.imports)
        for (final id in _givenInOrder[import.library.index])
          if (_declarations.kind(id) == .extension &&
              import.gives(_declarations.name(id)))
            id,
  };
}
