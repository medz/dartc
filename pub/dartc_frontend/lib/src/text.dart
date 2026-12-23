part of '../dartc_frontend.dart';

/// Strings made from values.
extension on _Builder {
  _Typed _text(String text) =>
      .of(_Value.string, _define(sources._string(text)));

  /// A String for [value], from its own `toString` when it has one.
  _Typed _stringOf(_Typed value) => switch (value.kind) {
    _Value.string => value,
    _Value.floating => _callOwn(floatingString.name, const [], [value]),
    _Value.integer => _callOwn(integerString.name, const [], [value]),
    _Value.boolean => _choose(
      value.word,
      () => _text('true'),
      () => _text('false'),
    ),
    _Value.nullValue => _text('null'),
    _Record(nullable: true, :final present) => _choose(
      _define(IsNull(value.lanes.first)),
      () => _text('null'),
      () => _recordText(_as(value, present)),
    ),
    _Record() => _recordText(value),
    _Functions(nullable: false) => _text('Closure'),
    _Functions(:final nonNull) => _choose(
      _define(IsNull(value.word)),
      () => _text('null'),
      () => _stringOf(value.as(nonNull)),
    ),
    final _Numbers numbers => _perNumber(value, numbers, _stringOf),
    _Value.optionalString => _choose(
      _define(IsNull(value.word)),
      () => _text('null'),
      () => value.as(_Value.string),
    ),
    _Instances(classes: [_], nullable: false) => _instanceText(value),
    _Instances(classes: [_], :final nonNull) => _choose(
      _define(IsNull(value.word)),
      () => _text('null'),
      () => _instanceText(value.as(nonNull)),
    ),
    _Value.managed || _Value.optionalBoolean || _Instances() => .of(
      _Value.string,
      _generalCall(_toStringGeneral, [_toGeneral(value).word]),
    ),
    _ => throw const _OutsideSlice(),
  };

  _Typed _concatenate(List<ValueId> parts) => .of(
    _Value.string,
    parts.length == 1 ? parts.single : _define(JoinStrings(parts, _tags)),
  );

  /// [Constant expressions](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L8660-L8679)
  /// All parts of a constant string participate in its identity.
  _Typed _composedString(Expression node) {
    final text = node.computeConstantValue()?.value?.toStringValue();
    if (text != null) return _text(text);
    if (node is AdjacentStrings) {
      return _concatenate([for (final s in node.strings) _expression(s).word]);
    }
    return _joined(_interpolated(node as StringInterpolation));
  }

  _Typed _joined(List<Object> parts) {
    final words = <ValueId>[], text = StringBuffer();
    void end() {
      if (text.isNotEmpty) words.add(_text('$text').word);
      text.clear();
    }

    for (final part in parts) {
      if (part is! _Typed) {
        text.write(part);
        continue;
      }
      end();
      words.add(_stringOf(part).word);
    }
    end();
    return _concatenate(words);
  }

  /// The literal text and the values of an interpolation. Each value becomes
  /// a String before the next one is evaluated, except an int, whose digits
  /// no later expression can change.
  /// [String interpolation](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L9723-L9770)
  List<Object> _interpolated(StringInterpolation node) => [
    for (final part in node.elements)
      switch (part) {
        InterpolationString(:final value) => value,
        InterpolationExpression(:final expression) => switch (_expression(
          expression,
        )) {
          _Typed(kind: _Value.integer) && final number => number,
          final value => _stringOf(value),
        },
      },
  ];

  /// Gives the parts of an interpolation to [buffer] one by one, since nothing
  /// else sees the String that they are.
  _Typed? _append(_Typed buffer, MethodInvocation node) {
    final name = node.methodName.name;
    if ((name, node.argumentList.arguments) case (
      'write' || 'writeln',
      [final Expression argument],
    )) {
      final types = library.typeProvider;
      _Typed send(
        String name,
        List<_Typed> values,
        DartType result, {
        _Access access = .method,
      }) => _send(
        buffer,
        (
          access: access,
          name: name,
          library: types.objectElement.library,
          types: const [],
          isOwn: false,
        ),
        [for (final value in values) (name: null, value: value)],
        result,
      );
      _Typed number(int n) => .of(_Value.integer, _define(IntLiteral(n)));
      final List<Object> parts = switch (argument) {
        StringInterpolation() => _interpolated(argument),
        SimpleStringLiteral(:final value) => [value],
        _ => [_expression(argument)],
      };
      if (parts case [_Typed(:final kind) && final value]
          when kind != _Value.integer && kind != _Value.string) {
        send('write', [value], types.voidType);
        parts.clear();
      }
      if (name == 'writeln') {
        final last = parts.lastOrNull;
        last is String ? parts.last = '$last\n' : parts.add('\n');
      }
      if (parts.isEmpty) return _null;
      // No code of the program runs between the parts.
      var at = send('_length', const [], types.intType, access: .getter);
      for (final part in parts) {
        at = switch (part) {
          '' => at,
          final String text => switch (_unitWord(text)) {
            final word? => send('_putWord', [
              number(word),
              number(text.length),
              at,
            ], types.intType),
            null => send('_putText', [_text(text), at], types.intType),
          },
          _Typed(kind: _Value.integer) && final number => send('_putInt', [
            number,
            at,
          ], types.intType),
          _ => send('_putText', [part as _Typed, at], types.intType),
        };
      }
      send('_length', [at], types.voidType, access: .setter);
      return _null;
    }
    return null;
  }

  /// The units of [text] in the bytes of a word, the first one in
  /// the lowest, or null if they do not fit.
  int? _unitWord(String text) =>
      text.length <= 8 && text.codeUnits.every((unit) => unit <= 0xff)
      ? text.codeUnits.reversed.fold(0, (word, unit) => word! << 8 | unit)
      : null;

  /// The console borrows a view of a literal, an int or a bool directly.
  _Typed _print(Expression argument) {
    final node = argument.unParenthesized;
    if (node is SimpleStringLiteral) {
      return _printLine(StringLiteral(node.value));
    }
    if (node is! StringInterpolation) return _printValue(_expression(node));
    final parts = _interpolated(node);
    final values = parts.whereType<_Typed>().toList();
    if (values.length == 1 && parts.whereType<String>().every((s) => s == '')) {
      return _printValue(values.single);
    }
    if (values.every((v) => v.kind == _Value.integer)) {
      return _printLine(
        IntegerText(parts.whereType<String>(), values.map((v) => v.word)),
      );
    }
    _define(WriteString(_joined(parts).word));
    return _null;
  }

  _Typed _printLine(TextOp text) {
    _define(StaticCall(consoleLine, [_define(text)]));
    return _null;
  }

  _Typed _printValue(_Typed value) {
    switch (value.kind) {
      case _Value.integer:
        return _printLine(IntToString(value.word));
      case _Value.nullValue:
        return _printLine(StringLiteral('null'));
      case _Value.boolean:
        final text = _boolText(value.word);
        _define(StaticCall(consoleLine, [text]));
      default:
        _define(WriteString(_stringOf(value).word));
    }
    return _null;
  }

  ValueId _boolText(ValueId value) {
    final yes = _block(), no = _block(), join = _block(1);
    _current.end = Branch(value, Edge(yes.id), Edge(no.id));
    _current = yes;
    yes.end = Jump(Edge(join.id, [_define(StringLiteral('true'))]));
    _current = no;
    no.end = Jump(Edge(join.id, [_define(StringLiteral('false'))]));
    _current = join;
    return join.parameters.single;
  }
}
