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

final class SourceFile(
  final Uri uri,
  final Tree tree,
  final Node unit, {
  required final Library library,

  /// The source that this is a part of, if it is one.
  final SourceFile? parent,
}) {
  final imports = <Import>[];

  /// The source whose imports are the nearest ones here.
  late final SourceFile scope = imports.isEmpty ? parent?.scope ?? this : this;

  /// The place of this among those that are the [scope] of some source.
  int index = -1;

  /// Whether an import of this source has the [prefix].
  bool hasPrefix(NameId prefix) => _prefixes.contains(prefix);
  late final _prefixes = {
    for (final import in imports)
      if (import.prefix != .none && import.prefix != .wildcard) import.prefix,
  };

  /// Whether an import of this source loads what is behind [prefix] later.
  bool defers(NameId prefix) => _deferred.contains(prefix);
  late final _deferred = {
    for (final import in imports)
      if (import.isDeferred) import.prefix,
  };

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

  /// The directive, and the source that has it.
  required final Node node,
  required final SourceFile file,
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

  /// The source that names the library, and then the parts in order, each in
  /// front of its own ones.
  final files = <SourceFile>[];

  /// The version of the language that all of them are in.
  LanguageVersion get version => files.first.tree.version;
  late final imports = [for (final file in files) ...file.imports];
  final exports = <Import>[];
}

/// The libraries of a program, in the order of their names.
typedef Libraries = ({List<Library> all, Library core, Library root});

/// What another reading of a program needs of this one: a source that is the
/// same then has the same tree. Both skip the same bodies.
final class Reading() {
  final names = Names();
  final trees = <Uri, (Tree, Node)>{};

  /// The version that each was parsed for, which the source can override.
  final _versions = <Uri, LanguageVersion>{};

  /// The sources that the last program asked for, also those that are missing.
  final asked = <Uri>{};

  /// Drops the trees of all but those.
  void forgetOthers() => trees.removeWhere((uri, _) => !asked.contains(uri));
}

/// Reads all libraries that the one at [root] needs. What is in [reading] is
/// not parsed again, and the rest comes there.
Libraries readLibraries(
  Sources sources,
  Reading reading,
  Uri root, {
  bool Function(Uri source)? skipsBodies,
}) {
  reading.asked.clear();
  final reader = _LibraryReader(sources, reading, skipsBodies ?? (_) => false);
  final core = reader.library(sources.core);
  final first = reader.library(root);
  reader.readAll(core);
  final libraries = reader.libraries.values.toList()
    ..sort((a, b) => '${a.uri}'.compareTo('${b.uri}'));
  for (final (index, library) in libraries.indexed) {
    library.index = library.files.first.index = index;
  }
  var count = libraries.length;
  for (final library in libraries) {
    for (final part in library.files.skip(1)) {
      if (part.scope == part) part.index = count++;
    }
  }
  return (all: libraries, core: core, root: first);
}

final class _LibraryReader(
  final Sources _sources,
  final Reading _reading,
  final bool Function(Uri source) _skipsBodies,
) {
  /// The parts of all libraries, each of which is in only one.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L20935-L20939)
  final _parts = <Uri>{};

  Names get _names => _reading.names;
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
      final file = _file(library, library.uri, library.askedFrom);
      if (_startsAsPart(file)) {
        if (library.askedFrom case (final other, final node)) {
          other.failAt(node, 'expected a library, found a part');
        }
        file.fail(0, 'expected a library, found a part');
      }
      _readDirectives(file);
      if (library != core && file.imports.every((i) => i.library != core)) {
        file.imports.add(Import(core, node: file.unit, file: file));
      }
    }
  }

  SourceFile _file(
    Library library,
    Uri uri,
    (SourceFile, Node)? from, {
    SourceFile? parent,
  }) {
    _reading.asked.add(uri);
    final source = _sources.read(uri);
    if (source == null) {
      if (from case (final file, final node)) {
        final isOurs = uri.isScheme('dart') || uri.isScheme('dartc');
        file.failAt(node, "no ${isOurs ? 'library' : 'file'} '$uri'");
      }
      throw ProgramFailure(uri, 0, 'no such file');
    }
    final version = _sources.versionOf(uri);
    try {
      final (tree, unit) = switch (_reading.trees[uri]) {
        final known?
            when _reading._versions[uri] == version &&
                _isSame(known.$1.source, source) =>
          known,
        _ => _reading.trees[uri] = _parsed(source, version, _skipsBodies(uri)),
      };
      _reading._versions[uri] = version;
      return SourceFile(uri, tree, unit, library: library, parent: parent);
    } on SyntaxFailure catch (failure) {
      throw ProgramFailure(uri, failure.offset, failure.message);
    }
  }

  (Tree, Node) _parsed(
    Uint8List source,
    LanguageVersion version,
    bool skipsBodies,
  ) {
    final unit = _parser.parse(
      _tree,
      source,
      version: version,
      skipsBodies: skipsBodies,
    );
    return (Tree.of(_tree), unit);
  }

  static bool _isSame(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void _readDirectives(SourceFile file) {
    final library = file.library..files.add(file);
    final tree = file.tree, directives = tree.leftPlace(file.unit);
    for (var i = 0; i < tree.count(directives); i++) {
      final node = tree.itemNode(directives, i);
      switch (tree.kind(node)) {
        case .import:
          file.imports.add(_import(file, node));
        case .export:
          library.exports.add(_import(file, node));
        case .part:
          final name = tree.leftNode(node);
          final uri = _resolve(file, name);
          final part = _file(library, uri, (file, name), parent: file);
          if (!_startsAsPart(part)) {
            file.failAt(name, "'$uri' has no 'part of'");
          }
          if (!_belongs(part, file)) {
            file.failAt(name, 'part belongs to another library');
          }
          if (part.tree.version != library.version) {
            file.failAt(
              name,
              'part has another language version than its library',
            );
          }
          if (library.files.any((file) => file.uri == uri)) {
            file.failAt(name, 'part is already in the library');
          }
          if (!_parts.add(uri)) {
            file.failAt(name, 'part is already in another library');
          }
          _readDirectives(part);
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

  /// Whether [file] is what [part] says it is a part of. Only a library has a
  /// name.
  bool _belongs(SourceFile part, SourceFile file) {
    final tree = part.tree, first = tree.leftPlace(part.unit);
    final node = tree.itemNode(first, 0), source = tree.leftNode(node);
    if (source.isNone) {
      return file.parent == null && tree.rightName(node) == _nameOf(file);
    }
    final uri = stringOf(tree, source);
    return uri != null && _sources.resolve(part.uri, uri) == file.uri;
  }

  static NameId _nameOf(SourceFile file) {
    final tree = file.tree, directives = tree.leftPlace(file.unit);
    if (tree.count(directives) == 0) return .none;
    final first = tree.itemNode(directives, 0);
    return tree.kind(first) == .library ? tree.leftName(first) : .none;
  }

  Import _import(SourceFile file, Node node) {
    final tree = file.tree, parts = ImportParts(tree.rightPlace(node));
    final name = _chosen(file, node, parts);
    final uri = _resolve(file, name);
    final combinators = parts.combinators(tree);
    return Import(
      library(uri)..askedFrom ??= (file, name),
      node: node,
      file: file,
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

  Uri _resolve(SourceFile file, Node text) {
    final tree = file.tree;
    final uri = tree.kind(text) == .packagePath
        ? _uriOf(file, text)
        : stringOf(tree, text);
    if (uri == null) {
      file.failAt(text, 'expected a string without interpolation');
    }
    return _sources.resolve(file.uri, uri);
  }

  /// What the path at [node], which has no quotes, stands for.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/future-releases/unquoted-imports/feature-specification.md#L464-L511)
  static String _uriOf(SourceFile file, Node node) {
    final start = file.tree.start(node), end = file.tree.left(node);
    final path = String.fromCharCodes(file.tree.source, start, end);
    if (path == 'dart') file.failAt(node, "no library is only 'dart'");
    if (path.startsWith('dart/')) return path.replaceFirst('/', ':');
    return path.contains('/')
        ? 'package:$path.dart'
        : 'package:$path/${path.split('.').last}.dart';
  }
}
