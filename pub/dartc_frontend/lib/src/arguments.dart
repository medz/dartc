part of '../dartc_frontend.dart';

/// The arguments of the command, which stay where the process keeps them.
extension on _Builder {
  void _nonnegative(ValueId value) {
    final zero = _literal(0);
    final negative = _define(IntLess(value, zero));
    _require(_define(WordEquals(negative, zero)), .range);
  }

  /// The argument of `main`, a list made of the words that the process gave.
  _Typed _commandArguments(_Typed given) {
    final core = library.typeProvider.objectType.element.library;
    final reader = core.getTopLevelFunction('_commandArguments')!;
    return _staticCall(_Routine(reader, const []), [_integer(given.word)]);
  }

  /// Calls `main` with as many of the arguments and of the message, which
  /// only an isolate can have, as it takes.
  /// [Scripts](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L20963-L20981)
  _Typed _callMain(List<_Typed> given) {
    final main = _bounding(_withBounds(routine));
    if (!sources._supports(main, resultUnused: true)) {
      throw const _OutsideSlice();
    }
    final positional = main.element.formalParameters
        .where((p) => p.isPositional)
        .length;
    final args = [for (final list in given) _commandArguments(list), _null];
    final bound = _bindArguments(main, [
      for (final value in args.take(positional)) (name: null, value: value),
    ], dynamicCall: true);
    _staticCall(main, bound);
    _runEvents();
    return _null;
  }
}
