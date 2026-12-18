part of '../dartc_frontend.dart';

/// Runtime type checks of a closed program on general words.
const _equalsGeneral = (library: 'dartc:general', name: '==');
const _identicalGeneral = (library: 'dartc:general', name: 'identical');
const _toStringGeneral = (library: 'dartc:general', name: 'toString');
const _twoWords = CallSignature(references: {0, 1});
const _oneWord = CallSignature(references: {0}, returnsReference: true);

extension on _Builder {
  ValueId _generalCall(Declaration op, List<ValueId> args) {
    final bits = op == _identicalGeneral ? 0 : _catchBits;
    final id = bits == 0
        ? op
        : (library: op.library, name: '${op.name}.catch$bits');
    sources._generalCalls[id] = (op, bits);
    final signature = op == _toStringGeneral ? _oneWord : _twoWords;
    if (bits == 0) return _define(StaticCall(id, args, signature: signature));
    return _catching(id, args, signature, bits);
  }

  GeneralTags get _tags => sources._generalTags;

  // MIR carries the exact binary64 word. Register moves preserve these
  // bits across integer and floating-point register banks.
  ValueId _double(double n) => _define(IntLiteral(_doubleBits(n)));

  /// A closed program can inspect a general word. An open one only passes
  /// it on, since the other compiler's objects have their own layouts.
  bool get _inspects => sources._closed;

  /// [value] of [kind] as one general word. Every class whose instances
  /// become general joins the classes that the dispatchers cover.
  ValueId _toGeneral(ValueId value, _Kind? kind) {
    switch (kind) {
      case _Value.managed || _Value.string || _Value.nullValue:
        return value;
      case _Instances(:final classes):
        sources._generalClasses.addAll(classes);
        return value;
      case _Value.floating when _inspects:
        sources._generalScalars.add(.floating);
        return _define(ToGeneral(value, .floating, boxTag: _tags.floating));
      case _Value.integer when _inspects:
        sources._generalScalars.add(.integer);
        return _define(ToGeneral(value, .integer, boxTag: _tags.integer));
      case _Value.boolean when _inspects:
        sources._generalScalars.add(.boolean);
        return _define(ToGeneral(value, .boolean));
      default:
        throw const _OutsideSlice();
    }
  }

  ValueId _general(Expression node) =>
      _toGeneral(_expression(node, passing: true), _kind(node));

  /// The word of a general value already known to have [kind].
  ValueId _fromGeneral(ValueId value, _Kind kind) => switch (kind) {
    _Value.integer => _define(FromGeneral(value, .integer)),
    _Value.floating => _define(FromGeneral(value, .floating)),
    _Value.boolean => _define(FromGeneral(value, .boolean)),
    _Value.string ||
    _Value.managed ||
    _Value.nullValue ||
    _Instances() => value,
    _ => throw const _OutsideSlice(),
  };

  /// [value] of kind [from] as kind [to], where the source type ensures
  /// the conversion holds.
  ValueId _convert(ValueId value, _Kind? from, _Kind to) {
    if (from == to ||
        from == _Value.nullValue &&
            (to == _Value.managed || to is _Instances && to.nullable)) {
      return value;
    }
    if (to == _Value.managed) return _toGeneral(value, from);
    if (from == _Value.managed) return _fromGeneral(value, to);
    if (from is _Instances && to is _Instances) return value;
    throw const _OutsideSlice();
  }

  /// The precise kind a general word has when its static type is [type].
  _Kind _precise(DartType type) {
    if (type.nullabilitySuffix != .none) return _Value.managed;
    if (type.isDartCoreInt) return _Value.integer;
    if (type.isDartCoreDouble) return _Value.floating;
    if (type.isDartCoreBool) return _Value.boolean;
    if (type.isDartCoreString) return _Value.string;
    return objects.declared(type) ?? _Value.managed;
  }

  /// Whether a general word holds an instance of [type]. Only the closed
  /// program's classes can have instances, so the test lists every one.
  ValueId _isGeneral(ValueId value, DartType type) {
    if (!_inspects) throw const _OutsideSlice();
    type = type.extensionTypeErasure;
    final system = element.library.typeSystem;
    final provider = element.library.typeProvider;
    bool fits(DartType source) => system.isSubtypeOf(source, type);
    if (type is DynamicType || type is VoidType || type.isDartCoreObject) {
      return fits(provider.nullType)
          ? _define(IntLiteral(1))
          : _define(_not(IsNull(value)));
    }
    if (type is! InterfaceType && type is! NeverType) {
      throw const _OutsideSlice();
    }
    final tags = _tags;
    final accepted = [
      if (fits(provider.nullType)) tags.none,
      if (fits(provider.intType)) tags.integer,
      if (fits(provider.doubleType)) tags.floating,
      if (fits(provider.boolType)) tags.boolean,
      if (fits(provider.stringType)) ...[tags.narrow, tags.wide],
      for (final c in objects.classes.values)
        if (fits(c.element.thisType)) c.tag,
    ];
    final tag = _define(ValueTag(value, tags));
    if (accepted.isEmpty) return _define(IntLiteral(0));
    ValueId matches(int t) => _define(WordEquals(tag, _define(IntLiteral(t))));
    return accepted.map(matches).reduce((a, b) => _define(IntAdd(a, b)));
  }

  /// If the source did not establish assignability, check it before the
  /// first unboxing, including dynamic arguments and covariant overrides.
  _Argument _checked(DartType type, _Argument arg, {DartType? source}) {
    final kind = arg.kind;
    final system = element.library.typeSystem;
    if (source != null && system.isSubtypeOf(source, type)) return arg;
    if (kind != _Value.managed && _assignable(type, kind) ||
        type is DynamicType ||
        type.isDartCoreObject && type.nullabilitySuffix != .none) {
      return arg;
    }
    if (!_inspects || !_representable(kind)) throw const _OutsideSlice();
    final word = _toGeneral(arg.value, kind);
    _require(_isGeneral(word, type), .typeError, 'TypeError');
    final to = _precise(type);
    return (name: arg.name, kind: to, value: _fromGeneral(word, to));
  }

  _Argument _evaluated(Expression expression, DartType type) =>
      _incoming(expression, type).checked;

  /// [Assignment](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L15920-L15965)
  /// The expression keeps the right operand's representation, even when
  /// a dynamic check unboxes the value for a setter or variable.
  ({ValueId result, _Argument checked}) _incoming(
    Expression rhs,
    DartType type,
  ) {
    final kind = _kind(rhs);
    if (kind == null) throw const _OutsideSlice();
    final value = _expression(rhs, passing: true);
    final _Argument arg = (name: null, kind: kind, value: value);
    if (_inspects && _representable(kind)) {
      return (
        result: value,
        checked: _checked(type, arg, source: rhs.staticType),
      );
    }
    if (!_assignable(type, kind)) throw const _OutsideSlice();
    return (result: value, checked: arg);
  }

  /// A String for [value] of [kind], from its own `toString` when it has one.
  ValueId _stringOf(ValueId value, _Kind? kind) => switch (kind) {
    _Value.string => value,
    _Value.floating => _decimal(floatingString, value),
    _Value.integer => _decimal(integerString, value),
    _Value.boolean => _narrowString(
      _choose(
        value,
        () => _stringConstant('true'),
        () => _stringConstant('false'),
      ),
    ),
    _Value.nullValue => _stringConstant('null'),
    _Instances(classes: [final c], nullable: false) when _inspects =>
      _instanceText(c, value),
    _Value.managed || _Instances() when _inspects => _generalCall(
      _toStringGeneral,
      [_toGeneral(value, kind)],
    ),
    _ => throw const _OutsideSlice(),
  };

  ValueId _decimal(Declaration service, ValueId value) => _narrowString(
    _define(
      StaticCall(service, [value], signature: stringSignatures[service]!),
    ),
  );

  ValueId _narrowString(ValueId value) {
    _strings[value] = (wide: false, bytes: null);
    return value;
  }

  ValueId _stringConstant(String text) {
    final ref = sources._string(text);
    final id = _define(ref);
    final wide = sources._constants.data[ref.symbol]!.tag == _tags.wide;
    _strings[id] = (wide: wide, bytes: text.length << (wide ? 1 : 0));
    return id;
  }

  /// Literal text has a known width and byte count. Decimal output is
  /// always narrow. Only other parts need to inspect a class tag.
  ValueId _concatenate(List<ValueId> parts) {
    if (parts.length == 1) return parts.single;
    final wide = parts.any((p) => _strings[p]?.wide == true);
    late final tag = _define(IntLiteral(_tags.narrow));
    final narrow = {
      for (final part in parts)
        if (!_strings.containsKey(part))
          part: _define(WordEquals(_define(ClassTag(part)), tag)),
    };
    final widen = wide || narrow.isEmpty
        ? null
        : _define(
            WordEquals(
              narrow.values.reduce((a, b) => _define(IntAnd(a, b))),
              _define(IntLiteral(0)),
            ),
          );
    final starts = <ValueId>[];
    final zero = _define(IntLiteral(0));
    var total = zero;
    for (final part in parts) {
      starts.add(total);
      final known = _strings[part];
      var size = switch (known?.bytes) {
        final n? => _define(IntLiteral(n)),
        null => _define(ReadField(part, 1)),
      };
      if (known?.wide != true && (wide || widen != null)) {
        // A narrow part takes two bytes a unit in a wide result.
        final grows = switch ((narrow[part], widen)) {
          (final n?, final w?) => _define(IntAnd(n, w)),
          (final n, final w) => n ?? w,
        };
        size = _define(
          IntAdd(
            size,
            grows == null ? size : _define(IntMultiply(grows, size)),
          ),
        );
      }
      total = total == zero ? size : _define(IntAdd(total, size));
    }
    ValueId make(int tag) => _define(NewByteList(tag, total));
    final result = widen == null
        ? make(wide ? _tags.wide : _tags.narrow)
        : _choose(widen, () => make(_tags.wide), () => make(_tags.narrow));
    if (widen == null) _strings[result] = (wide: wide, bytes: null);
    for (final (i, part) in parts.indexed) {
      _define(
        StaticCall(copyString, [
          result,
          starts[i],
          part,
        ], signature: stringSignatures[copyString]!),
      );
    }
    return result;
  }

  /// Borrowed UTF-8 bytes of a String, for the duration of [use].
  ValueId _withUtf8(ValueId text, ValueId Function(ValueId) use) {
    final bytes = _define(
      StaticCall(stringUtf8, [text], signature: stringSignatures[stringUtf8]!),
    );
    final result = use(_define(Utf8View(bytes)));
    _define(KeepAlive(bytes));
    return result;
  }

  /// `==` with the null rule, then the left operand's operator.
  ValueId _equality(
    Expression left,
    Expression right, {
    bool inverted = false,
  }) {
    final a = _kind(left), b = _kind(right);
    final x = _expression(left, passing: true);
    final y = _expression(right, passing: true);
    final ValueId equal;
    if (a == _Value.floating && b == _Value.floating) {
      equal = _define(DoubleEquals(x, y));
    } else if (a == _Value.integer && b == _Value.floating) {
      equal = _define(IntDoubleEquals(x, y));
    } else if (a == _Value.floating && b == _Value.integer) {
      equal = _define(IntDoubleEquals(y, x));
    } else if (a == _Value.string && b == _Value.string) {
      equal = _define(
        StaticCall(stringEquals, [
          x,
          y,
        ], signature: stringSignatures[stringEquals]!),
      );
    } else if (a == b && (a == _Value.integer || a == _Value.boolean)) {
      equal = _define(WordEquals(x, y));
    } else if (a == _Value.nullValue || b == _Value.nullValue) {
      // Only null is equal to null, and null is the word 0 in every kind
      // that can hold it.
      final other = a == _Value.nullValue ? (y, b) : (x, a);
      equal =
          const {
            _Value.integer,
            _Value.boolean,
            _Value.floating,
          }.contains(other.$2)
          ? _define(IntLiteral(0))
          : _define(IsNull(other.$1));
    } else {
      if (!_inspects) throw const _OutsideSlice();
      equal = _generalCall(_equalsGeneral, [
        _toGeneral(x, a),
        _toGeneral(y, b),
      ]);
    }
    return inverted
        ? _define(WordEquals(equal, _define(IntLiteral(0))))
        : equal;
  }
}

extension on _Builder {
  bool _comparesGeneral(Expression left, Expression right) {
    if (!_inspects) return false;
    final a = _kind(left), b = _kind(right);
    return _representable(a) && _representable(b);
  }

  /// [If-null expressions](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L16337-L16344)
  ValueId _ifNull(BinaryExpression node) {
    final kind = _kind(node), first = _kind(node.leftOperand);
    if (kind == null || !_representable(first)) throw const _OutsideSlice();
    final left = _expression(node.leftOperand, passing: true);
    ValueId fallback() => _convert(
      _expression(node.rightOperand, passing: true),
      _kind(node.rightOperand),
      kind,
    );
    if (first == _Value.nullValue) return fallback();
    ValueId present() => _convert(left, first, kind);
    if (first == _Value.managed || first is _Instances && first.nullable) {
      return _choose(_define(IsNull(left)), fallback, present);
    }
    return present();
  }

  InterfaceType? _coreType(_Kind? kind) {
    final provider = element.library.typeProvider;
    return switch (kind) {
      _Value.nullValue => provider.nullType,
      _Value.integer => provider.intType,
      _Value.boolean => provider.boolType,
      _Value.string => provider.stringType,
      _Value.floating => provider.doubleType,
      _ => null,
    };
  }

  ValueId _testGeneral(
    Expression operand,
    DartType type, {
    required bool inverted,
  }) {
    if (_coreType(_kind(operand)) case final scalar?) {
      _expression(operand);
      // [Extension type tests](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.3/extension-types/feature-specification.md#L1446-L1449)
      final matches = element.library.typeSystem.isSubtypeOf(
        scalar,
        type.extensionTypeErasure,
      );
      return _define(IntLiteral(matches != inverted ? 1 : 0));
    }
    final test = _isGeneral(_general(operand), type);
    return inverted ? _define(WordEquals(test, _define(IntLiteral(0)))) : test;
  }

  /// [Cast](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L17884-L17892)
  ValueId _castGeneral(Expression operand, DartType type) {
    final arg = _evaluated(operand, type);
    return _convert(arg.value, arg.kind, _precise(type));
  }

  /// [Null check](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.12/nnbd/feature-specification.md#L1408-L1413)
  /// An unboxed scalar is already non-null, even if its bits are zero.
  ValueId _nonNull(Expression operand, DartType result) {
    final kind = _kind(operand);
    if (kind is! _Instances && !(_inspects && _representable(kind))) {
      throw const _OutsideSlice();
    }
    final value = _expression(operand, passing: true);
    if (kind is _Instances ||
        kind == _Value.managed ||
        kind == _Value.nullValue) {
      _require(_define(_not(IsNull(value))), .typeError, 'TypeError');
    }
    return kind == _Value.managed
        ? _fromGeneral(value, _precise(result))
        : value;
  }

  ValueId _textOf(Expression node) =>
      _stringOf(_expression(node, passing: true), _kind(node));

  /// [Constant expressions](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L8660-L8679)
  /// All parts of a constant string participate in its identity.
  ValueId _composedString(Expression node) {
    final text = node.computeConstantValue()?.value?.toStringValue();
    if (text != null) return _stringConstant(text);
    if (node is AdjacentStrings) {
      return _concatenate([for (final s in node.strings) _expression(s)]);
    }
    return _interpolated((node as StringInterpolation).elements);
  }

  /// [String interpolation](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L9723-L9770)
  ValueId _interpolated(List<InterpolationElement> elements) => _concatenate([
    for (final part in elements)
      if (part case InterpolationExpression(:final expression))
        _textOf(expression)
      else if (part case InterpolationString(:final value)
          when value.isNotEmpty)
        _stringConstant(value),
  ]);
}

/// The kinds that have a general word.
bool _representable(_Kind? kind) =>
    kind is _Instances ||
    const {
      _Value.integer,
      _Value.floating,
      _Value.boolean,
      _Value.string,
      _Value.managed,
      _Value.nullValue,
    }.contains(kind);

extension on _Builder {
  ValueId _expressionBody(Expression node) => switch (node) {
    DoubleLiteral(:final value) when _inspects => _double(value),
    IntegerLiteral(value: final n?)
        when _inspects && _kind(node) == _Value.floating =>
      _double(n.toDouble()),
    PrefixExpression(:final operator, :final operand)
        when _inspects &&
            operator.lexeme == '-' &&
            _kind(operand) == _Value.floating =>
      _define(
        IntAdd(_expression(operand), _define(IntLiteral(-0x8000000000000000))),
      ),
    PrefixedIdentifier(
      identifier: SimpleIdentifier(element: final GetterElement get),
    )
        when _inspects &&
            get.library.isDartCore &&
            get.variable.isConst &&
            get.returnType.isDartCoreDouble =>
      _double(
        get.variable.computeConstantValue()?.toDoubleValue() ??
            (throw const _OutsideSlice()),
      ),
    BinaryExpression(:final operator)
        when operator.lexeme == '||' || operator.lexeme == '&&' =>
      _booleanValue(node),
    BinaryExpression(
      :final leftOperand,
      rightOperand: ast.NullLiteral(),
      :final operator,
    )
        when (operator.lexeme == '==' || operator.lexeme == '!=') &&
            (_kind(leftOperand) is _Instances ||
                _shapes(leftOperand, _kind(leftOperand)) != null) =>
      _nullTest(leftOperand, inverted: operator.lexeme == '!='),
    BinaryExpression(:final leftOperand, :final rightOperand, :final operator)
        when (operator.lexeme == '==' || operator.lexeme == '!=') &&
            _comparesGeneral(leftOperand, rightOperand) =>
      _equality(leftOperand, rightOperand, inverted: operator.lexeme == '!='),
    BinaryExpression(:final operator) when operator.lexeme == '??' => _ifNull(
      node,
    ),
    PostfixExpression(:final operand, :final operator)
        when executable && operator.lexeme == '!' =>
      _nonNull(operand, node.staticType!),
    PrefixExpression(:final operator, :final operand)
        when operator.lexeme == '!' && _kind(operand) == _Value.boolean =>
      _define(WordEquals(_expression(operand), _define(IntLiteral(0)))),
    IsExpression(:final expression, :final type, :final notOperator)
        when _kind(expression) == _Value.managed ||
            _inspects &&
                const {
                  _Value.integer,
                  _Value.boolean,
                  _Value.string,
                  _Value.floating,
                }.contains(_kind(expression)) =>
      _testGeneral(expression, type.type!, inverted: notOperator != null),
    AsExpression(:final expression, :final type)
        when _inspects && _representable(_kind(expression)) =>
      _castGeneral(expression, type.type!),
    IsExpression(:final expression, :final type, :final notOperator) =>
      _typeOperation(expression, type.type!, inverted: notOperator != null),
    AsExpression(:final expression, :final type)
        when _shapes(expression, _kind(expression)) != null =>
      _typeOperation(expression, type.type!, cast: true),
    _ => _primary(node),
  };
}
