part of '../dartc_translation.dart';

extension on _Builder {
  /// Evaluates the [target] once. Each section starts from its value, which is
  /// also that of the whole expression.
  /// [Cascades](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L14640-L14744)
  _Typed _cascade(Node node, Node target) {
    final value = _expression(target);
    final isAware = source.kind(node) == .nullCascade;
    void sections(_Typed target) {
      for (final section in source.all(source.tree.rightPlace(node))) {
        _cascaded = target;
        _tested = null;
        _expression(section);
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
