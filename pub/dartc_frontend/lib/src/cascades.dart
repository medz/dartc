part of '../dartc_frontend.dart';

extension on _Builder {
  /// Evaluates the target once. Each section starts from its value, which is
  /// also that of the whole expression.
  /// [Cascades](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L14640-L14744)
  _Typed _cascade(CascadeExpression node) {
    final value = _expression(node.target);
    void sections(_Typed target) {
      for (final section in node.cascadeSections) {
        _tested = (source: node.target, value: target);
        _expression(section);
      }
    }

    final outside = _tested;
    try {
      final absent = node.isNullAware ? _isNull(value) : null;
      if (absent == null) {
        if (!node.isNullAware || value.kind != _Value.nullValue) {
          sections(value);
        }
        return value;
      }
      final type = element.library.typeSystem.promoteToNonNull(
        node.target.staticType!,
      );
      _choose(absent, () => _null, () {
        sections(_present(value, type));
        return _null;
      }, _modified(node));
      return value;
    } finally {
      _tested = outside;
    }
  }

  /// What a selector applies to. A section of a cascade starts from the
  /// target of the cascade.
  Expression? _targetOf(Expression selector) => switch (selector) {
    PropertyAccess(isCascaded: true, :final realTarget) => realTarget,
    IndexExpression(isCascaded: true, :final realTarget) => realTarget,
    MethodInvocation(isCascaded: true, :final realTarget) => realTarget,
    PropertyAccess(:final target) ||
    IndexExpression(:final target) ||
    MethodInvocation(:final target) => target,
    _ => null,
  };
}
