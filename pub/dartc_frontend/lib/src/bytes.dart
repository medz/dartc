part of '../dartc_frontend.dart';

/// A final local with a known constructor. The binding cannot change
/// between evaluating the receiver and checking the index.
typedef _ByteList = ({ValueId base, ValueId count, bool booleans});

extension on _Builder {
  bool _localBytes(VariableElement v, InstanceCreationExpression init) {
    final type = init.staticType, name = init.constructorName.name?.name;
    if (!v.isFinal ||
        _cells.containsKey(v) ||
        type is! InterfaceType ||
        type != v.type ||
        init.isConst) {
      return false;
    }
    final args = init.argumentList.arguments;
    final bool booleans;
    if (type.isDartCoreList &&
        name == 'filled' &&
        _valueType(type.typeArguments.single) == _Value.boolean &&
        args.length == 2 &&
        args.last is BooleanLiteral &&
        !(args.last as BooleanLiteral).value) {
      booleans = true;
    } else if (type.element.name == 'Uint8List' &&
        type.element.library.uri.toString() == 'dart:typed_data' &&
        (name == null || name == 'new') &&
        args.length == 1) {
      booleans = false;
    } else {
      return false;
    }
    final size = args.first as Expression;
    if (!_int(size.staticType)) throw const _OutsideSlice();
    final count = _expression(size);
    _nonnegative(count);
    final tag = booleans ? sources.booleanList : sources.byteList;
    final base = _define(NewByteList(tag, count));
    _byteLists[v] = (base: base, count: count, booleans: booleans);
    return true;
  }

  void _nonnegative(ValueId value) {
    final zero = _define(IntLiteral(0));
    final negative = _define(IntLess(value, zero));
    _require(_define(WordEquals(negative, zero)), .range, 'RangeError');
  }

  ValueId? _byteExpression(Expression node) {
    if (node case PrefixedIdentifier(:final prefix, :final identifier)
        when identifier.name == 'length') {
      return _byteLists[prefix.element]?.count;
    }
    final (index, rhs) = switch (node) {
      IndexExpression() => (node, null),
      AssignmentExpression(
        leftHandSide: final IndexExpression lhs,
        :final operator,
        :final rightHandSide,
      )
          when operator.lexeme == '=' =>
        (lhs, rightHandSide),
      _ => (null, null),
    };
    if (index == null ||
        index.isNullAware ||
        index.target is! SimpleIdentifier) {
      return null;
    }
    final array = _byteLists[(index.target as SimpleIdentifier).element];
    if (array == null) return null;
    if (!_int(index.index.staticType)) throw const _OutsideSlice();
    final key = _expression(index.index);
    // The argument to []= is evaluated even if the call will fail.
    final value = rhs == null ? null : _expression(rhs);
    _nonnegative(key);
    _require(_define(IntLess(key, array.count)), .range, 'RangeError');
    if (rhs == null) return _define(ReadByte(array.base, key));
    final kind = array.booleans ? _Value.boolean : _Value.integer;
    if (_valueType(rhs.staticType) != kind) throw const _OutsideSlice();
    _define(WriteByte(array.base, key, value!));
    return value;
  }
}
