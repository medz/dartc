part of '../dartc_frontend.dart';

/// Libraries that are imported deferred are part of the program, or of its
/// modules if it is split. Whatever their prefix names fails until the import is executed.
/// [Deferred imports](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L20390-L20450)
extension on _Builder {
  /// Checks that the library of the prefix in [name] is loaded, before any
  /// arguments are evaluated.
  void _checkLoaded(Expression? name) => _checkPrefix(_prefixIn(name));

  /// Checks that the library which [type] names is loaded.
  void _checkTypeLoaded(NamedType type) =>
      _checkPrefix(type.importPrefix?.element);

  void _checkPrefix(Element? prefix) {
    if (!_isDeferred(prefix)) return;
    final import = _deferredImport(prefix as PrefixElement);
    _callMember(_importMethod('check'), import, const []);
  }

  /// The object that [prefix] has for the whole run.
  _Typed _deferredImport(PrefixElement prefix) {
    final cls = objects.own(_importClass, const []);
    final feature = sources._features?.of(prefix);
    final id = sources._imports[prefix] ??= Declaration(
      library: 'dartc:imports',
      name: '${sources._imports.length}',
    );
    return _kept(id, cls.kind, (f) {
      final create = cls.element.unnamedConstructor!;
      return f._instantiate(_Routine(create, const []), [
        f._text(prefix.name!),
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

bool _isDeferred(Element? prefix) =>
    prefix is PrefixElement && prefix.fragments.any((f) => f.isDeferred);

Element? _prefixIn(Expression? name) => switch (name) {
  SimpleIdentifier(element: final PrefixElement prefix) => prefix,
  PrefixedIdentifier(:final prefix) => prefix.element,
  _ => null,
};

/// Whether [e] is what a deferred import adds to its library.
bool _loadsLibrary(TopLevelFunctionElement e) =>
    e == e.library.loadLibraryFunction;
