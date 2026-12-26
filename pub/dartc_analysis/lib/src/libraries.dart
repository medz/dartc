import 'dart:typed_data';

import 'package:dartc_syntax/dartc_syntax.dart';

import 'failure.dart';
import 'ids.dart';
import 'literals.dart';

/// Where the sources of a program come from.
abstract interface class Sources() {
  /// The place of the core library.
  Uri get core;

  /// What the source is called that [uri] means inside of the one [from]. It
  /// has one name, by which its own relative ones are found.
  Uri resolve(Uri from, String uri);

  Uint8List? read(Uri source);

  /// The version of the language in which [source] is, unless it asks for
  /// another one: that of the package that it belongs to.
  LanguageVersion versionOf(Uri source);

  /// Whether [source] is one of a library that comes with the language.
  bool isSystem(Uri source);

  /// The value of the constant [name] of the environment.
  String? environment(String name);
}

final class SourceFile(final Uri uri, final Tree tree, final Node unit) {
  Never fail(int offset, String message) =>
      throw ProgramFailure(uri, offset, message);

  Never failAt(Node node, String message) => throw ProgramFailure(
    uri,
    tree.start(node),
    message,
    node: tree.kind(node).isNamedInside ? .none : node,
  );

  /// Where each line starts.
  late final List<int> _lines = lineStarts(tree.source);

  /// The line and the column of the byte [offset], as [positionIn] counts.
  ({int line, int column}) positionOf(int offset) =>
      positionAmong(tree.source, _lines, offset);
}

/// An import or an export.
final class Import(
  final Library library, {

  /// The directive in the first source of the library that has it.
  required final Node node,
  final NameId prefix = .none,
  final bool isDeferred = false,

  /// The lists of names behind `show` and `hide`, in order.
  final List<({bool shows, Set<NameId> names})> combinators = const [],
}) {
  bool gives(NameId name) => combinators.every(
    (combinator) => combinator.names.contains(name) == combinator.shows,
  );
}

final class Library(final Uri uri, {required final bool isSystem}) {
  /// Its place among the libraries of the program, by their names.
  int index = -1;

  /// Its declaration, which owns those outside of classes.
  DeclarationId id = .none;

  /// The directive that was the first one to name this library.
  (SourceFile, Node)? askedFrom;

  /// The source that has the imports, and then the parts.
  final files = <SourceFile>[];

  /// The version of the language that all of them are in.
  LanguageVersion get version => files.first.tree.version;
  final imports = <Import>[];
  final exports = <Import>[];

  late final prefixes = {
    for (final import in imports)
      if (import.prefix != .none && import.prefix != .wildcard) import.prefix,
  };

  /// Whether the libraries behind [prefix] are loaded later.
  bool defers(NameId prefix) => _deferred.contains(prefix);
  late final _deferred = {
    for (final import in imports)
      if (import.isDeferred) import.prefix,
  };
}

/// The libraries of a program, in the order of their names.
typedef Libraries = ({List<Library> all, Library core, Library root});

/// Reads all libraries that the one at [root] needs.
Libraries readLibraries(
  Sources sources,
  Names names,
  Uri root, {
  bool Function(Uri source)? skipsBodies,
}) {
  final reader = _LibraryReader(sources, names, skipsBodies ?? (_) => false);
  final core = reader.library(sources.core);
  final first = reader.library(root);
  reader.readAll(core);
  final libraries = reader.libraries.values.toList()
    ..sort((a, b) => '${a.uri}'.compareTo('${b.uri}'));
  for (final (index, library) in libraries.indexed) {
    library.index = index;
  }
  return (all: libraries, core: core, root: first);
}

final class _LibraryReader(
  final Sources _sources,
  final Names _names,
  final bool Function(Uri source) _skipsBodies,
) {
  late final _parser = Parser(_names);

  /// What each source is read into before it is copied.
  final _tree = Tree();
  final libraries = <Uri, Library>{};
  final _toRead = <Library>[];

  Library library(Uri uri) => libraries[uri] ??= () {
    final library = Library(uri, isSystem: _sources.isSystem(uri));
    _toRead.add(library);
    return library;
  }();

  void readAll(Library core) {
    // The list grows while it is read.
    for (var i = 0; i < _toRead.length; i++) {
      final library = _toRead[i];
      final file = _file(library.uri, library.askedFrom);
      if (_startsAsPart(file)) {
        if (library.askedFrom case (final other, final node)) {
          other.failAt(node, 'expected a library, found a part');
        }
        file.fail(0, 'expected a library, found a part');
      }
      library.files.add(file);
      _readDirectives(library, file);
      if (library != core && library.imports.every((i) => i.library != core)) {
        library.imports.add(Import(core, node: file.unit));
      }
    }
  }

  SourceFile _file(Uri uri, (SourceFile, Node)? from) {
    final source = _sources.read(uri);
    if (source == null) {
      if (from case (final file, final node)) {
        file.failAt(node, "no file '$uri'");
      }
      throw ProgramFailure(uri, 0, 'no such file');
    }
    try {
      final unit = _parser.parse(
        _tree,
        source,
        version: _sources.versionOf(uri),
        skipsBodies: _skipsBodies(uri),
      );
      return SourceFile(uri, Tree.of(_tree), unit);
    } on SyntaxFailure catch (failure) {
      throw ProgramFailure(uri, failure.offset, failure.message);
    }
  }

  void _readDirectives(Library library, SourceFile file) {
    final tree = file.tree, directives = tree.leftPlace(file.unit);
    for (var i = 0; i < tree.count(directives); i++) {
      final node = tree.itemNode(directives, i);
      switch (tree.kind(node)) {
        case .import:
          library.imports.add(_import(library, file, node));
        case .export:
          library.exports.add(_import(library, file, node));
        case .part:
          final name = tree.leftNode(node);
          final uri = _resolve(library, file, name);
          final part = _file(uri, (file, name));
          if (!_isPart(part)) {
            file.failAt(name, "'$uri' has no 'part of'");
          }
          if (!_belongs(part, library, file)) {
            file.failAt(name, 'part belongs to another library');
          }
          if (part.tree.version != library.version) {
            part.fail(0, 'part has another language version than its library');
          }
          if (library.files.any((file) => file.uri == uri)) {
            file.failAt(name, 'part is already in the library');
          }
          library.files.add(part);
        default:
          break;
      }
    }
  }

  static bool _startsAsPart(SourceFile file) {
    final tree = file.tree, directives = tree.leftPlace(file.unit);
    return tree.count(directives) > 0 &&
        tree.kind(tree.itemNode(directives, 0)) == .partOf;
  }

  static bool _isPart(SourceFile file) =>
      _startsAsPart(file) &&
      file.tree.count(file.tree.leftPlace(file.unit)) == 1;

  /// Whether what [part] says it is a part of is the [library], whose first
  /// source is [file].
  bool _belongs(SourceFile part, Library library, SourceFile file) {
    final tree = part.tree, first = tree.leftPlace(part.unit);
    final node = tree.itemNode(first, 0), source = tree.leftNode(node);
    if (source.isNone) return tree.rightName(node) == _nameOf(file);
    final uri = stringOf(tree, source);
    return uri != null && _sources.resolve(part.uri, uri) == library.uri;
  }

  static NameId _nameOf(SourceFile file) {
    final tree = file.tree, directives = tree.leftPlace(file.unit);
    if (tree.count(directives) == 0) return .none;
    final first = tree.itemNode(directives, 0);
    return tree.kind(first) == .library ? tree.leftName(first) : .none;
  }

  Import _import(Library from, SourceFile file, Node node) {
    final tree = file.tree, parts = ImportParts(tree.rightPlace(node));
    final name = _chosen(file, node, parts);
    final uri = _resolve(from, file, name);
    final combinators = parts.combinators(tree);
    return Import(
      library(uri)..askedFrom ??= (file, name),
      node: node,
      prefix: parts.prefix(tree),
      isDeferred: parts.modifiers(tree).has(.deferred),
      combinators: [
        for (var i = 0; i < tree.count(combinators); i++)
          if (tree.itemNode(combinators, i) case final combinator)
            (
              shows: tree.kind(combinator) == .show,
              names: _namesIn(tree, tree.leftPlace(combinator)),
            ),
      ],
    );
  }

  static Set<NameId> _namesIn(Tree tree, Place list) => {
    for (var i = 0; i < tree.count(list); i++) NameId(tree.item(list, i)),
  };

  /// The string that names the library: the first one whose condition holds.
  Node _chosen(SourceFile file, Node node, ImportParts parts) {
    final tree = file.tree, configurations = parts.configurations(tree);
    for (var i = 0; i < tree.count(configurations); i++) {
      final configuration = tree.itemNode(configurations, i);
      final value = tree.rightPlace(configuration);
      final wanted = tree.nodeAt(value, 0);
      final actual = _sources.environment(
        _names.text(tree.leftName(configuration)),
      );
      final text = wanted.isNone ? 'true' : stringOf(tree, wanted);
      if (actual == text) return tree.nodeAt(value, 1);
    }
    return tree.leftNode(node);
  }

  Uri _resolve(Library library, SourceFile file, Node text) {
    final uri = stringOf(file.tree, text);
    if (uri == null) {
      file.failAt(text, 'expected a string without interpolation');
    }
    return _sources.resolve(library.uri, uri);
  }
}
