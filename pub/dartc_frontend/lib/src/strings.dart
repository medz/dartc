part of '../dartc_frontend.dart';

extension on _Builder {
  ValueId? _stringExpression(Expression node) => switch (node) {
    MethodInvocation(
      target: final source?,
      methodName: SimpleIdentifier(element: final MethodElement method),
      :final argumentList,
      typeArguments: null,
    )
        when (method.name == 'codeUnitAt' || method.name == 'substring') &&
            _stringMember(source, method) =>
      _stringCall(source, method, argumentList),
    IndexExpression(target: _?) => _stringIndex(node),
    PrefixedIdentifier(
      prefix: final Expression source,
      identifier: final member,
    ) ||
    PropertyAccess(target: final source?, propertyName: final member)
        when member.element?.library?.isDartCore == true =>
      _stringProperty(source, member),
    _ => null,
  };

  bool _stringMember(Expression source, Element? member) =>
      member?.enclosingElement ==
          element.library.typeProvider.stringType.element &&
      _kind(source) == _Value.string;

  /// A read-only codeUnits view needs only its owner. No list identity or
  /// mutable list operations are available through this representation.
  ValueId? _unitsOf(Expression node) {
    final e = node.unParenthesized;
    if (e is SimpleIdentifier) return _unitViews[e.element];
    if (e is! PrefixedIdentifier && e is! PropertyAccess) return null;
    final (source, member) = _property(e);
    if (source != null &&
        member.name == 'codeUnits' &&
        _stringMember(source, member.element)) {
      return _expression(source);
    }
    return null;
  }

  bool _localUnits(VariableElement v, Expression init) {
    final type = v.type;
    if (type is! InterfaceType ||
        !type.isDartCoreList ||
        !_int(type.typeArguments.single) ||
        _cells.containsKey(v) ||
        closures.plan(element).writes.containsKey(v)) {
      return false;
    }
    final owner = _unitsOf(init);
    if (owner == null) return false;
    _unitViews[v] = owner;
    return true;
  }

  ValueId _units(ValueId text) => _define(StringLength(text, _tags.wide));

  ValueId? _stringProperty(Expression source, SimpleIdentifier member) {
    final name = member.name;
    if (name != 'length' && name != 'isEmpty' && name != 'isNotEmpty') {
      return null;
    }
    final text = _stringMember(source, member.element)
        ? _expression(source)
        : _unitsOf(source);
    if (text == null) return null;
    final n = _units(text);
    return switch (name) {
      'isEmpty' => _define(WordEquals(n, _number(0))),
      'isNotEmpty' => _define(IntLess(_number(0), n)),
      _ => n,
    };
  }

  /// [String indexing](https://github.com/medz/dartc/blob/3edd276e172a8afaf4b1258893dcf00277bc60c2/src/sdk/std/lib/core/string.dart#L192-L224)
  /// returns one unit, even when that splits a surrogate pair.
  ValueId? _stringIndex(IndexExpression access) {
    final source = access.target!, method = access.element;
    if (method == null || !method.library.isDartCore) return null;
    final string = _stringMember(source, method);
    final text = string ? _expression(source) : _unitsOf(source);
    if (text == null) return null;
    final index = _evaluated(access.index, method.formalParameters.single.type);
    return _checkedUnit(text, index.value, asString: string);
  }

  void _stringBounds(MirOp test) =>
      _require(_define(test), .range, 'RangeError', cold: true);

  ValueId _checkedUnit(ValueId text, ValueId index, {bool asString = false}) {
    _stringBounds(IntBelow(index, _units(text)));
    return asString
        ? _slice(text, index, _define(IntAdd(index, _number(1))))
        : _define(StringUnit(text, index, _tags.wide));
  }

  /// [Arguments](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13051-L13057)
  /// are all evaluated before checking the half-open interval.
  ValueId _stringCall(
    Expression source,
    MethodElement method,
    ArgumentList list,
  ) {
    final text = _expression(source);
    final args = _arguments(list);
    final params = method.formalParameters;
    final start = _checked(params.first.type, args.first).value;
    if (method.name == 'codeUnitAt') return _checkedUnit(text, start);
    final length = _units(text);
    var end = length;
    if (args.length == 2) {
      final arg = _checked(params.last.type, args.last);
      end = switch (arg.kind) {
        _Value.integer => arg.value,
        _Value.nullValue => length,
        _Value.managed => _choose(
          _define(IsNull(arg.value)),
          () => length,
          () => _fromGeneral(arg.value, _Value.integer),
        ),
        _ => throw const _OutsideSlice(),
      };
    }
    // Unsigned start <= end <= length also excludes both negative bounds.
    _stringBounds(_not(IntBelow(end, start)));
    if (end != length) _stringBounds(_not(IntBelow(length, end)));
    return _slice(text, start, end);
  }

  ValueId _slice(ValueId text, ValueId start, ValueId end) => _define(
    StaticCall(sliceString, [
      text,
      start,
      end,
    ], signature: stringSignatures[sliceString]!),
  );
}
