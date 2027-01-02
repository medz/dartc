part of '../dartc_frontend.dart';

/// The names of the classes that dispatchers cover, in the order of their tags.
final class _Names(final Map<int, String> byTag) {
  /// The table that has them, once some code needs it.
  Declaration? id;

  bool isOf(Map<int, String> names) =>
      names.length == byTag.length &&
      names.keys.every((tag) => names[tag] == byTag[tag]);
}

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
    _Functions(nullable: false) => _functionText(value),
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
    _Value.managed ||
    _Value.optionalBoolean ||
    _Instances() ||
    _Pointer() => .of(
      _Value.string,
      _generalCall(_toStringGeneral, [_toGeneral(value).word]),
    ),
    _ => throw const _OutsideSlice(),
  };

  _Typed _concatenate(List<ValueId> parts) => .of(
    _Value.string,
    parts.length == 1 ? parts.single : _define(JoinStrings(parts, _tags)),
  );

  /// [Constant expressions](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L8662-L8681)
  /// All parts of a constant string participate in its identity.
  _Typed _composedString(Node node) {
    final text = source.constantOr(node)?.text;
    return text != null ? _text(text) : _joined(_interpolated(node));
  }

  _Typed _joined(List<Object> parts) => _concatenate([
    for (final part in _merged(parts))
      if (part is _Typed)
        _stringOf(part).word
      else if (part != '')
        _text(part as String).word,
  ]);

  /// The literal text and the values of a string in turn, where [adjacent
  /// strings](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L9478)
  /// are one. Each value becomes a String before the next one is evaluated,
  /// except an int, whose digits no later expression can change.
  /// [String interpolation](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L9725-L9772)
  List<Object> _interpolated(Node node) => _merged([
    for (final string
        in source.kind(node) == .adjacentStrings
            ? source.all(source.tree.leftPlace(node))
            : [node])
      if (stringOf(source.tree, string) case final text?)
        text
      else
        for (final (i, text) in textsAround(source.tree, string).indexed) ...[
          if (i > 0) _shownPart(string, 2 * i - 1),
          text,
        ],
  ]);

  _Typed _shownValue(_Typed value) =>
      value.kind == _Value.integer ? value : _stringOf(value);

  _Typed _shown(Node node) {
    final value = _expression(node);
    _showParts(value, node);
    return value;
  }

  Object _shownPart(Node string, int place) {
    final parts = source.tree.leftPlace(string);
    return _shownValue(_shown(source.tree.itemNode(parts, place)));
  }

  bool _isText(Node node) => switch (source.kind(node)) {
    .string || .interpolation || .adjacentStrings => true,
    _ => false,
  };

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
  _Typed? _append(_Typed buffer, Node node, String name) {
    if ((name, source.values(node)) case (
      'write' || 'writeln',
      [final argument],
    )) {
      final types = model;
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
          library: types.objectType.element.library,
          types: const [],
          isOwn: false,
        ),
        [for (final value in values) (name: null, value: value)],
        result,
      );
      _Typed number(int n) => .of(_Value.integer, _define(IntLiteral(n)));
      // With many shapes, writing the digits directly saves more than the
      // word and integer writers cost. A single join is smaller for a few.
      bool split(_Record kind) {
        if (kind.nullable || !kind.fields.contains(_Value.integer)) {
          return false;
        }
        final cls = (buffer.kind as _Instances).classes.single;
        final parameter = cls.element.getMethod(name)!.formalParameters.single;
        return _sharedRecords(parameter, kind);
      }

      final parts = _isText(argument)
          ? _interpolated(argument)
          : switch (_expression(argument)) {
              _Typed(kind: final _Record kind) && final record
                  when split(kind) =>
                _recordParts(record, forBuffer: true),
              final value => <Object>[value],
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
  _Typed _print(Node argument) {
    final node = source.bare(argument);
    if (!_isText(node)) return _printValue(_shown(node));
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
    return _writeLine(_joined(parts));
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
        return _writeLine(_stringOf(value));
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
    // Few classes gain nothing from it. To ask for the names of all would build
    // this again whenever one of them changes.
    final table = classes.length <= _few ? null : _nameTable;
    final tabled = {
      for (final c in classes)
        if (table != null && table.names.containsKey(c.tag)) c.tag,
    };
    if (table == null || tabled.length <= _few) {
      return _tellByTag(model.stringType, tag, {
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
  /// words, and these names, or null if the whole texts take less. The
  /// answer is the same for each function that tells the texts, because names
  /// and texts of the same classes together would take the most.
  ({Declaration id, Map<int, String> names})? get _nameTable {
    const rest = 18, code = 150;
    // Each function asks for the names itself, because it is built anew if one
    // of them no longer holds for all objects of its class.
    final names = {for (final c in _covered()) c.tag: ?_knownName(c)};
    if (names.length <= _few) return null;
    var known = sources._names;
    if (known == null || !known.isOf(names)) {
      known = sources._names = _Names(names);
    }
    final first = names.keys.first, last = names.keys.last;
    final tags = sources._tags;
    final [places] = sources._ask(() => [tags.count(first, last)]);
    if (places + code >= names.length * rest) return null;
    final id = known.id ??= sources._tableOf(
      ConstantTable(names.keys, [
        for (final name in names.values) sources._string(name).symbol,
      ]),
    );
    return (id: id, names: names);
  }

  /// The type that every instance of [c] shows, if they have the same.
  String? _knownName(_Class c) {
    final type = _shownOf(c);
    return c.element is EnumElement || type.isOpen ? null : type.text;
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
    _ when !type.isOpen => [type.text],
    InterfaceType(:final element, isNullable: false) => [
      '${element.name}<',
      for (final (i, argument) in type.typeArguments.indexed) ...[
        if (i > 0) ', ',
        ..._typeText(argument),
      ],
      '>',
    ],
    _ => [_typeOfWord(_typeWord(type))],
  };

  /// The tags of the functions that the text of any object names.
  Set<int> get _shownTags => {
    for (final kind in sources._ask(closures.shows.toList, .shown))
      for (final t in _targetsOf(kind)) t.tag,
  };

  /// The declaration of [function], if it is one of [shown]. Such a text is the only way from a function to its name.
  _Typed _functionText(_Typed function, [Set<int>? shown]) {
    final kind = function.kind as _Functions, targets = kind.targets;
    if (kind.isOpen) {
      return _defer(
        Declaration(library: 'dartc:functions', name: '${kind.key}.toString'),
        [function],
        _Value.string,
        (f, words) =>
            f._functionText(words.single.as(_Functions(f._targetsOf(kind)))),
      );
    }
    final tag = _define(ClassTag(function.word));
    if (shown != null) {
      final named = [
        for (final t in targets)
          if (shown.contains(t.tag)) t,
      ];
      _Typed plain() => _text('Function');
      if (named.isEmpty) return plain();
      return _choose(
        _anyOf(tag, {for (final t in targets) t.tag: shown.contains(t.tag)}),
        () => _functionText(function.as(_Functions(named))),
        plain,
      );
    }
    final names = {for (final t in targets) t.tag: _declaredName(t.element)};
    return _callOwn('_describeFunction', const [], [
      _describedText(_runtimeType(function)),
      _tellByTag(
        model.stringType,
        tag,
        names.map((t, text) => .new(t, _address(sources._string(text).symbol))),
        (tabled) => _selectByTag(
          [
            for (final MapEntry(:key, :value) in names.entries)
              if (!tabled.contains(key)) (key, value),
          ],
          () => tag,
          (text, _, _) => _text(text),
        ),
      ),
    ]);
  }

  /// The name of [e] as `_describeFunction` takes it.
  String _declaredName(ExecutableElement e) => switch (e) {
    // All share this. Names of their own would add much more than they tell.
    LocalFunctionElement(name: '') => '<closure>',
    ConstructorElement(enclosingElement: ExtensionTypeElement()) =>
      ' ${_nameWithin(e)}',
    ConstructorElement() => '.${e.name}',
    MethodElement(isStatic: true) => 'static ${_nameWithin(e)}',
    _ => _nameWithin(e),
  };

  /// The name of [e] with those of the declarations around it.
  String _nameWithin(Element e) {
    final name = e.name ?? '', around = e.enclosingElement;
    if (e is LocalFunctionElement) {
      return '${_nameWithin(e.owner)}.${name == '' ? '<closure>' : name}';
    }
    final outer = around is InstanceElement ? around.name : '';
    return outer == '' ? name : '$outer.$name';
  }

  _Typed _constantName(EnumElement e, _Typed receiver, [String prefix = '']) {
    final index = _define(ReadField(receiver.word, 0));
    final names = [for (final c in e.constants) '$prefix${c.name}'];
    return _tellByTag(
      model.stringType,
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
