part of '../dartc_frontend.dart';

extension on _Builder {
  /// Evaluates the [target] once. Each section starts from its value, which is
  /// also that of the whole expression.
  /// [Cascades](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L14642-L14746)
  _Typed _cascade(Node node, Node target) {
    final places = source.all(source.tree.rightPlace(node)).every(_setsPlace);
    final value = places ? _evaluate(target) : _expression(target);
    final isAware = source.kind(node) == .nullCascade;
    void sections(_Typed target) {
      for (final section in source.all(source.tree.rightPlace(node))) {
        _cascaded = target;
        _tested = null;
        _evaluate(section);
      }
    }

    final outside = (_tested, _cascaded);
    try {
      final absent = isAware ? _isNull(value) : null;
      if (absent == null) {
        if (!isAware || value.kind != _Value.nullValue) sections(value);
        return value;
      }
      final type = model.promoteToNonNull(_typeOf(target));
      _choose(absent, () => _null, () {
        sections(_present(value, type));
        return _null;
      }, _modified(node));
      return value;
    } finally {
      _tested = outside.$1;
      _cascaded = outside.$2;
    }
  }
}
