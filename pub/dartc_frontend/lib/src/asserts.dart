part of '../dartc_frontend.dart';

extension on _Builder {
  /// Evaluates the message only if the condition is false.
  /// [Assert](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L19902-L19929)
  void _assert(Assertion node) {
    if (!sources.checksAssertions || element.library.isInSdk) return;
    final variables = _modified(node.condition);
    final test = _condition(node.condition);
    final pass = _block(), fail = _block();
    test(pass, fail);
    final values = _values(variables);
    _current = fail;
    fail.cold = true;
    _normal(() {
      final message = node.message;
      if (message == null) _callError(.other, 'AssertionError');
      _assertionFailed(_expression(message));
    });
    _enter(pass, variables, values);
  }

  Never _assertionFailed(_Typed message) {
    if (_catchBits & _ExceptionKind.other.bit != 0) {
      _raise(.other, _literal(0));
    }
    _uncaught(_joined(['Assertion failed: ', message]));
  }
}
