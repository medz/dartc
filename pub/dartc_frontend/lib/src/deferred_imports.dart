part of '../dartc_frontend.dart';

/// Libraries that are imported deferred are part of the program, or of its
/// modules if it is split. Whatever their prefix names fails until the import is executed.
/// [Deferred imports](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L20392-L20452)
extension on _Builder {
  /// Checks that the library of the prefix in front of [name], or of what is
  /// itself that prefix, is loaded, before any arguments are evaluated. The
  /// name is [from] this source unless another is given.
  void _checkLoaded(Node? name, {Source? from}) {
    final prefix = _deferredPrefix(name, from ?? source);
    if (prefix == null) return;
    _callMember(_importMethod('check'), _deferredImport(prefix), const []);
  }

  /// The prefix of a deferred import that [node] is or starts with.
  _Prefix? _deferredPrefix(Node? node, [Source? from]) {
    final source = from ?? this.source;
    if (node == null) return null;
    final tree = source.tree;
    final NameId name;
    switch (source.kind(node)) {
      case .property || .instantiate || .constructorName:
        return _deferredPrefix(source.left(node), source);
      case .prefixedType:
        name = NameId(tree.field(tree.leftPlace(node), 0));
      case .name when source.body.meaning(node) == Meaning.none:
        name = tree.leftName(node);
      default:
        return null;
    }
    final file = source.model.program.scopes.prefixIn(source.file, name);
    return file != null && file.defers(name) ? (file, name) : null;
  }

  /// The object that [prefix] has for the whole run.
  _Typed _deferredImport(_Prefix prefix) {
    final cls = objects.own(_importClass, const []);
    final feature = sources._features?.of(prefix);
    final id = sources._imports[prefix] ??= Declaration(
      library: 'dartc:imports',
      name: '${sources._imports.length}',
    );
    return _kept(id, cls.kind, (f) {
      final create = cls.element.getConstructor('new')!;
      return f._instantiate(_Routine(create, const []), [
        f._text(source.text(prefix.$2)),
        if (feature != null) f._integer(f._literal(feature)),
      ]);
    });
  }

  _Routine _importMethod(String name) => _Routine(
    objects.own(_importClass, const []).element.getMethod(name)!,
    const [],
  );

  String get _importClass =>
      sources._features == null ? '_DeferredImport' : '_FeatureImport';
}

/// The prefix of a deferred import, and the source that has the import.
typedef _Prefix = (SourceFile, NameId);
