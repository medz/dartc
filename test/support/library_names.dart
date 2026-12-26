import 'syntax.dart';

/// The names in [compiler] that say something else in another one of
/// [libraries], which are the sources of the libraries that dartc brings.
///
/// The front end asks for functions and classes of the libraries by name, also
/// for private ones, and has to find the same one whatever a program imports.
List<String> ambiguousNames(
  Iterable<String> libraries,
  Iterable<String> compiler,
) {
  final owners = <String, Set<String>>{};
  for (final path in libraries) {
    final source = Syntax(path, skipsBodies: true), tree = source.tree;
    final part = source.directives
        .where((node) => tree.kind(node) == .partOf)
        .firstOrNull;
    final library = part == null
        ? path
        : Uri.file(path)
              .resolve(stringOf(tree, tree.leftNode(part))!)
              .toFilePath();
    for (final node in source.declarations) {
      if (tree.kind(node) == .function || tree.kind(node) == .classLike) {
        (owners[source.nameOf(node)] ??= {}).add(library);
      }
    }
  }
  final found = <String>[];
  for (final path in compiler) {
    final source = Syntax(path);
    for (final text in _textsIn(source, [source.unit])) {
      final all = owners[text] ?? const {};
      if (all.length > 1) found.add('$path: $text of ${all.join(', ')}');
    }
  }
  return found;
}

/// The strings in [compiler] that name a package of a program.
///
/// dartc compiles all packages alike. What makes one of them fast has to be
/// something that the optimizer sees in the code of any. The packages that dartc
/// itself is made of declare what the compiler implements.
List<String> namedPackages(Iterable<String> compiler) {
  final found = <String>[];
  final name = RegExp(r'^package:(?!dartc(_libraries)?/)\w+');
  for (final path in compiler) {
    final source = Syntax(path);
    for (final text in _textsIn(source, source.declarations)) {
      if (name.hasMatch(text)) found.add('$path: $text');
    }
  }
  return found;
}

/// Each string without interpolation in [nodes] of [source].
List<String> _textsIn(Syntax source, List<Node> nodes) {
  final texts = <String>[];
  for (final node in nodes) {
    source.visit(node, (node) {
      if (source.tree.kind(node) == .string) {
        texts.add(stringOf(source.tree, node)!);
      }
    });
  }
  return texts;
}
