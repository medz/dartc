part of '../dartc_frontend.dart';

/// The arguments of the command, which stay where the process keeps them.
extension on _Builder {
  void _nonnegative(ValueId value) {
    final zero = _literal(0);
    final negative = _define(IntLess(value, zero));
    _require(_define(WordEquals(negative, zero)), .range);
  }

  _Typed? _argumentProperty(ValueId list, String name) {
    ValueId count() => _define(ListLength(list));
    switch (name) {
      case 'length':
        return _integer(count());
      case 'first' || 'last' || 'single':
        final n = count(), zero = _literal(0), one = _literal(1);
        final valid = name == 'single' ? _define(WordEquals(n, one)) : n;
        _require(valid, .noElement);
        final index = name == 'last' ? _define(IntSubtract(n, one)) : zero;
        return .of(_Value.argument, _define(ArgumentAt(list, index)));
      default:
        return null;
    }
  }

  _Typed _argumentAt(ValueId list, ValueId index) {
    _nonnegative(index);
    final count = _define(ListLength(list));
    _require(_define(IntLess(index, count)), .range);
    return .of(_Value.argument, _define(ArgumentAt(list, index)));
  }

  _Typed _parseInt(List<_Argument> args) {
    if (args case [
      (name: null, value: _Typed(kind: _Value.argument, :final word)),
    ]) {
      final number = _define(NewCells(1));
      final valid = _define(StaticCall(parseArgument, [word, number]));
      _require(valid, .format);
      return _integer(_define(ReadCell(number, 0)));
    }
    throw const _OutsideSlice();
  }
}
