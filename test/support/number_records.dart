import 'syntax.dart';

/// Where the compiler puts records of numbers with field names in a collection.
///
/// A type argument that is a record of numbers has code of its own, so that a
/// program does not allocate for it. Each kind of record adds about 100 KB to
/// the compiler, for as many lists, maps and iterables as it goes through. An
/// object of a class shares the code of all other references, and a record
/// without names that of all records with the same numbers.
List<String> collectedNumberRecords(Iterable<String> paths) {
  final types = _Types(), sources = [for (final path in paths) Syntax(path)];
  sources.forEach(types.declare);
  return [
    for (final source in sources)
      for (final type in _typeArguments(source))
        if (types.isExact(source, type) && types.hasNames(source, type))
          '${source.path}:${source.positionOf(source.tree.start(type)).line}',
  ];
}

/// The type arguments in [source].
List<Node> _typeArguments(Syntax source) {
  final tree = source.tree, found = <Node>[];
  source.visit(source.unit, (node) {
    final list = switch (tree.kind(node)) {
      .namedType || .prefixedType || .instantiate => tree.rightPlace(node),
      .list || .setOrMap || .listPattern || .mapPattern => tree.leftPlace(node),
      .call || .create => Arguments(tree.rightPlace(node)).types(tree),
      _ => Place.none,
    };
    found.addAll(source.all(list));
  });
  return found;
}

/// The types of the compiler by name. A private one belongs to its package.
final class _Types() {
  final _named = <String, (Syntax, Node)>{};

  static const _numbers = {'int', 'double', 'num', 'bool'};

  String _key(Syntax source, String name) =>
      name.startsWith('_') ? '${source.path.split('/')[1]} $name' : name;

  void declare(Syntax source) {
    final tree = source.tree;
    for (final node in source.declarations) {
      final right = tree.rightPlace(node);
      final type = switch (tree.kind(node)) {
        .alias => tree.nodeAt(right, 1),
        .extensionType => _represented(source, ClassParts(right).primary(tree)),
        _ => Node.none,
      };
      if (!type.isNone) {
        _named[_key(source, source.nameOf(node))] = (source, type);
      }
    }
  }

  /// The type that the primary [constructor] of an extension type stands for.
  Node _represented(Syntax source, Node constructor) {
    final tree = source.tree;
    final parts = ConstructorParts(tree.rightPlace(constructor));
    final [parameter] = source.all(parts.parameters(tree));
    return ParameterParts(tree.rightPlace(parameter)).type(tree);
  }

  /// Whether [type] is a number or a record of numbers.
  bool isExact(Syntax source, Node type) {
    final (at, node) = _resolved(source, type);
    return switch (at.tree.kind(node)) {
      .namedType => _numbers.contains(at.nameOf(node)),
      .recordType => _fields(at, node).every(
        (field) => isExact(
          at,
          ParameterParts(at.tree.rightPlace(field)).type(at.tree),
        ),
      ),
      _ => false,
    };
  }

  /// Whether [type] is a record with a field name or has one that is.
  bool hasNames(Syntax source, Node type) {
    final (at, node) = _resolved(source, type);
    return at.tree.kind(node) == .recordType &&
        _fields(at, node).any((field) {
          final parts = ParameterParts(at.tree.rightPlace(field));
          return parts.modifiers(at.tree).has(.named) ||
              hasNames(at, parts.type(at.tree));
        });
  }

  /// What [type] names in the end, without the question mark behind it.
  (Syntax, Node) _resolved(Syntax source, Node type) {
    var (at, node) = (source, type);
    while (true) {
      final next = switch (at.tree.kind(node)) {
        .nullableType => (at, at.tree.leftNode(node)),
        .namedType => _named[_key(at, at.nameOf(node))],
        _ => null,
      };
      if (next == null) return (at, node);
      (at, node) = next;
    }
  }

  List<Node> _fields(Syntax source, Node type) =>
      source.all(source.tree.leftPlace(type));
}
