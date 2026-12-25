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
    return _joined(_interpolated(node as ast.StringLiteral));
  }

  _Typed _joined(List<Object> parts) => _concatenate([
    for (final part in _merged(parts))
      if (part is _Typed)
        _stringOf(part).word
      else if (part != '')
        _text(part as String).word,
  ]);

  /// The literal text and the values of a string in turn, where [adjacent
  /// strings](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L9476)
  /// are one. Each value becomes a String before the next one is evaluated,
  /// except an int, whose digits no later expression can change.
  /// [String interpolation](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L9723-L9770)
  List<Object> _interpolated(ast.StringLiteral node) => _merged([
    for (final string in node is AdjacentStrings ? node.strings : [node])
      if (string is SimpleStringLiteral)
        string.value
      else
        for (final part in (string as StringInterpolation).elements)
          switch (part) {
            InterpolationString(:final value) => value,
            InterpolationExpression(:final expression) => switch (_expression(
              expression,
            )) {
              _Typed(kind: _Value.integer) && final number => number,
              final value => _stringOf(value),
            },
          },
  ]);

  /// [parts] with each run of literal texts as one.
  List<Object> _merged(List<Object> parts) {
    final merged = <Object>[];
    for (final part in parts) {
      if ((merged.lastOrNull, part) case (final String text, String())) {
        merged.last = '$text$part';
      } else {
        merged.add(part);
      }
    }
    return merged;
  }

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
        ast.StringLiteral() => _interpolated(argument),
        _ => [_expression(argument)],
      };
      if (parts case [_Typed(:final kind) && final value]
          when kind != _Value.integer && kind != _Value.string) {
        send('write', [value], types.voidType);
        parts.clear();
      }
      final all = name == 'writeln' ? _merged([...parts, '\n']) : parts;
      if (all.isEmpty) return _null;
      // No code of the program runs between the parts.
      var at = send('_length', const [], types.intType, access: .getter);
      for (final part in all) {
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
    if (node is! ast.StringLiteral) return _printValue(_expression(node));
    final parts = _interpolated(node);
    if (parts case [final String text]) return _printLine(StringLiteral(text));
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

/// What an object without text of its own shows.
extension on _Builder {
  /// What the toString of Object, or of Enum, tells of [receiver].
  _Typed _objectText(_Typed receiver) {
    final kind = receiver.kind;
    if (kind is! _Instances || kind.types.isNotEmpty) {
      throw const _OutsideSlice();
    }
    final tag = _define(ClassTag(receiver.word)), classes = kind.classes;
    _Typed select(bool Function(int tag) admits) => _selectByTag(
      [
        for (final c in classes)
          if (admits(c.tag)) (c.tag, c),
      ],
      () => tag,
      (c, _, _) => _classText(c, receiver),
    );
    final table = _nameTable;
    final tabled = {
      for (final c in classes)
        if (table != null && table.tags.contains(c.tag)) c.tag,
    };
    if (table == null || tabled.length <= _few) {
      return _tellByTag(library.typeProvider.stringType, tag, {
        for (final c in classes)
          c.tag: switch (_knownName(c)) {
            final name? => _address(
              sources._string("Instance of '$name'").symbol,
            ),
            null => null,
          },
      }, (tabled) => select((tag) => !tabled.contains(tag)));
    }
    _Typed named() {
      final name = _define(SelectedConstant(tag, table.id));
      return _joined(["Instance of '", _Typed.of(_Value.string, name), "'"]);
    }

    if (tabled.length == classes.length) return named();
    return _choose(
      _anyOf(tag, {for (final c in classes) c.tag: tabled.contains(c.tag)}),
      named,
      () => select((tag) => !tabled.contains(tag)),
    );
  }

  /// The table that has the name of each class whose objects can be general
  /// words, and the tags of these, or null if the whole texts take less. The
  /// answer is the same for each function that tells the texts, because names
  /// and texts of the same classes together would take the most.
  ({Declaration id, Set<int> tags})? get _nameTable {
    const rest = 18, code = 150;
    final names = [
      for (final c in _covered())
        if (_knownName(c) case final name?) (c.tag, name),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    if (names.length <= _few) return null;
    final first = names.first.$1, last = names.last.$1;
    final [places] = sources._ask(() => [sources._tags.count(first, last)]);
    if (places + code >= names.length * rest) return null;
    final id = sources._tableOf(
      ConstantTable(names.map((n) => n.$1), [
        for (final (_, name) in names) sources._string(name).symbol,
      ]),
    );
    return (id: id, tags: {for (final (tag, _) in names) tag});
  }

  /// The type that every instance of [c] shows, if they have the same.
  String? _knownName(_Class c) {
    final type = _shownOf(c);
    return c.element is EnumElement || _isOpen(type)
        ? null
        : type.getDisplayString();
  }

  _Typed _classText(_Class c, _Typed receiver) {
    if (c.element case final EnumElement e) {
      return _constantName(e, receiver, '${e.name}.');
    }
    return _viewing(
      c,
      receiver.word,
      () => _joined(["Instance of '", ..._typeText(_shownOf(c)), "'"]),
    );
  }

  /// The parts of the text for [type]. Only the arguments of a class that are
  /// not known here need a type at run time.
  List<Object> _typeText(DartType type) => switch (type) {
    _ when !_isOpen(type) => [type.getDisplayString()],
    InterfaceType(:final element, nullabilitySuffix: .none) => [
      '${element.name}<',
      for (final (i, argument) in type.typeArguments.indexed) ...[
        if (i > 0) ', ',
        ..._typeText(argument),
      ],
      '>',
    ],
    _ => [_typeOfWord(_typeWord(type))],
  };

  _Typed _constantName(EnumElement e, _Typed receiver, [String prefix = '']) {
    final index = _define(ReadField(receiver.word, 0));
    final names = [for (final c in e.constants) '$prefix${c.name}'];
    return _tellByTag(
      library.typeProvider.stringType,
      index,
      {
        for (final (i, name) in names.indexed)
          i: _address(sources._string(name).symbol),
      },
      (_) => _selectByTag(
        names.indexed.toList(),
        () => index,
        (name, _, _) => _text(name),
      ),
    );
  }

  /// The name of an enum value of any class.
  _Typed _enumName(_Typed value) {
    final kind = value.kind as _Instances;
    if (kind.nullable) throw const _OutsideSlice();
    if (kind.types.isNotEmpty) {
      return _defer(
        Declaration(library: 'dartc:members', name: '${kind.key}.name'),
        [value],
        _Value.string,
        (f, words) => f._enumName(words.single.as(f.objects.whole(kind))),
      );
    }
    return _selectByTag(
      [for (final c in kind.classes) (c.tag, c.element as EnumElement)],
      () => _define(ClassTag(value.word)),
      (e, _, _) => _constantName(e, value),
    );
  }
}
