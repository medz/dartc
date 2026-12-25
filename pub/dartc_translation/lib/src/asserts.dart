part of '../dartc_translation.dart';

extension on _Builder {
  /// Evaluates the message only if the condition is false.
  /// [Assert](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L19902-L19929)
  void _assert(Node node) {
    final condition = source.left(node), message = source.right(node);
    if (!sources.checksAssertions || element.library.isInSdk) return;
    final variables = _modified(condition);
    final test = _condition(condition);
    final pass = _block(), fail = _block();
    test.call(pass, fail);
    final values = _values(variables);
    _current = fail;
    fail.cold = true;
    _normal(() {
      if (message.isNone) _fail(.assertion);
      _throwNew(_toGeneral(_assertionError(_expression(message))).word);
    });
    _enter(pass, variables, values);
  }

  _Typed _assertionError(_Typed message) {
    final core = model.objectType.element.library;
    final constructor = _Routine(
      core.getClass('AssertionError')!.getConstructor('new')!,
      const [],
    );
    return _instantiate(
      constructor,
      _bindArguments(constructor, [(name: null, value: message)]),
    );
  }
}
