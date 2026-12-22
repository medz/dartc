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
}
