part of '../dartc_frontend.dart';

/// Tests against types.
/// [Type test](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L17845-L17892)
extension on _Builder {
  _Typed _test(_Typed value, DartType type, {required bool inverted}) {
    final test = _hasType(value, type);
    return _boolean(inverted ? _define(_isZero(test)) : test);
  }

  /// Whether [value] is an instance of [type]. What the kind already says
  /// needs no test.
  /// [Extension type tests](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.3/extension-types/feature-specification.md#L1446-L1449)
  ValueId _hasType(_Typed value, DartType type) {
    type = scope.resolve(type);
    final kind = value.kind;
    if (_proves(value, type)) return _literal(1);
    type = _unproven(value.type, type);
    if (_isOpen(type)) return _hasOpenType(value, type);
    final provider = library.typeProvider;
    bool fits(DartType own) => library.typeSystem.isSubtypeOf(own, type);
    // Not both null and the rest have the type, or it would be assignable.
    ValueId orNull(DartType present) {
      final absent = _define(IsNull(value.word));
      if (fits(provider.nullType)) return absent;
      return fits(present) ? _define(_isZero(absent)) : _literal(0);
    }

    switch (kind) {
      case _Value.managed:
        return _isGeneral(value, type);
      case _Instances():
        return _isInstance(value, kind, type);
      case _Numbers():
        return _anyOf(value.lanes.first, {
          if (kind.none) _Numbers.nullLane: fits(provider.nullType),
          if (kind.integer) _Numbers.integerLane: fits(provider.intType),
          if (kind.floating) _Numbers.floatingLane: fits(provider.doubleType),
        });
      case _Value.optionalString:
        return orNull(provider.stringType);
      case _Value.optionalBoolean:
        return orNull(provider.boolType);
      case _Record():
        return _isRecord(value, kind, type);
      case _Functions():
        return _isFunction(value, kind, type);
      case _Storage():
        return _literal(0);
      default:
        if (_coreType(kind) == null) throw const _OutsideSlice();
        return _literal(0);
    }
  }

  /// Whether [value] is an instance of [type], which only a run tells.
  ValueId _hasOpenType(_Typed value, DartType type) {
    final kind = value.kind, system = library.typeSystem;
    ValueId takesNull() =>
        _typeCall('_acceptsNull', [_typeOfWord(_typeWord(type))]);
    if (kind == _Value.nullValue) return takesNull();
    if (value.type case final own?
        when _admitsNull(kind) &&
            system.isSubtypeOf(system.promoteToNonNull(own), type)) {
      return _choose(
        _isNull(value)!,
        () => _boolean(takesNull()),
        () => _flag(true),
      ).word;
    }
    if (type is InterfaceType &&
        !type.isDartAsyncFutureOr &&
        kind is _Instances) {
      return _isInstance(value, kind, type);
    }
    if (type is FunctionType && kind is _Functions) {
      return _isFunction(value, kind, type);
    }
    if (type is RecordType && kind is _Record) {
      return _isRecord(value, kind, type);
    }
    if (_coreType(kind) case final core? when !_canHave(core, type)) {
      return _literal(0);
    }
    return kind is _Instances && !kind.nullable || kind == _Value.managed
        ? _isOfType(value, _typeOfWord(_typeWord(type)))
        : _isSubtypeWord(_runtimeType(value, isShown: false).word, type);
  }

  /// Whether [value], an object or a general word, has the type [wanted]. A
  /// general word takes more to test, so all such tests share a function.
  ValueId _isOfType(_Typed value, _Typed wanted) {
    sources._testsTypes = true;
    return (value.kind == _Value.managed
            ? _defer(
                Declaration(library: 'dartc:types', name: 'any is of a type'),
                [value, wanted],
                _Value.boolean,
                (f, words) {
                  final [value, wanted] = words;
                  f._exitForCovered(value, wanted);
                  f._exitForCovered(value, wanted, isSecond: true);
                  return f._isOther(value, wanted);
                },
              )
            : _choose(
                _isCovered(value, wanted),
                () => _flag(true),
                () => _isOther(value, wanted),
              ))
        .word;
  }

  /// Whether [value] has the type [wanted], which mostly covers its tag. Only
  /// another tag needs the own type of [value].
  _Typed _isOther(_Typed value, _Typed wanted) {
    _current.cold = true;
    return _defer(
      Declaration(
        library: 'dartc:types',
        name: '${value.kind.key} has another type',
      ),
      [value, wanted],
      _Value.boolean,
      (f, words) {
        final [value, wanted] = words;
        if (value.kind == _Value.managed) {
          f._exitForRecord(value, wanted);
          f._exitForObject(value, wanted);
        } else if (f._canBeList(value.kind)) {
          f._exitForCovered(value, wanted, isSecond: true);
        }
        return f._hasOwnType(value, wanted);
      },
    );
  }

  void _exitForCovered(_Typed value, _Typed wanted, {bool isSecond = false}) =>
      _onTrue(
        _isCovered(value, wanted, isSecond: isSecond),
        () => _exit(_flag(true)),
      );

  /// Whether the tag of [value] is in the first range that [wanted] covers, or
  /// in the second one.
  ValueId _isCovered(_Typed value, _Typed wanted, {bool isSecond = false}) {
    ValueId right(ValueId word, int count) =>
        _define(IntShiftRight(word, _literal(count), signed: false));
    ValueId low(ValueId word, int mask) =>
        _define(IntAnd(word, _literal(mask)));
    final [slot, last] = sources._coverage;
    final counts = _define(ReadField(wanted.word, last));
    final (first, count) = isSecond
        ? (right(counts, 44), low(right(counts, 32), sources._mostMore))
        : (_define(ReadField(wanted.word, slot)), low(counts, 0xffffffff));
    final tag = value.kind == _Value.managed
        ? ValueTag(value.word, _tags)
        : ClassTag(value.word);
    final at = _define(IntSubtract(_define(tag), first));
    return _define(IntBelow(at, count));
  }

  bool _canBeList(_Kind kind) =>
      kind is! _Instances || objects.all(kind).any((c) => _Tags.isList(c.tag));

  /// Whether the type that [value] has is a subtype of [wanted].
  _Typed _hasOwnType(_Typed value, _Typed wanted) => _boolean(
    _typeCall('_isSubtype', [_runtimeType(value, isShown: false), wanted]),
  );

  /// Leaves with whether [value] has the type [wanted] if it is an object and a
  /// table has the types of all. If both have the same class, this compares the
  /// type arguments that the object holds and makes no type of them.
  void _exitForObject(_Typed value, _Typed wanted) {
    final types = {for (final c in _covered()) c: sources._typeOf(c)};
    final table = _typeTable(types);
    if (table == null || !types.values.any(_isOpen)) return;
    final object = value.word;
    final tags = {for (final c in types.keys) c.tag};
    final isObject = _matchTags(
      _presentTags,
      () => _define(ValueTag(object, _tags)),
      tags,
    );
    _onTrue(isObject.word, () {
      final own = _typeAt(table, object), fields = _typeFields(object);
      _exit(_boolean(_typeCall('_isSubtypeWithin', [own, fields, wanted])));
    });
  }

  /// Leaves with whether [value] has the type [wanted] if it is a record. Each
  /// field has to have its own type if that is one of records with this shape.
  void _exitForRecord(_Typed value, _Typed wanted) {
    final boxes = sources._madeBoxes;
    final tag = _define(ValueTag(value.word, _tags));
    _onTag(tag, [for (final box in boxes) box.tag], () {
      _exit(
        _perBox(
          value.word,
          boxes,
          (record, box) => _choose(
            _typeCall('_hasForm', [wanted, _recordForm(box.kind)]),
            () => _hasFields(record, wanted, 0),
            () => _hasOwnType(value, wanted),
          ),
        ),
      );
    });
  }

  /// Whether the fields of [record] from [first] on have the arguments of
  /// [type].
  _Typed _hasFields(_Typed record, _Typed type, int first) {
    if (first == (record.kind as _Record).fields.length) return _flag(true);
    final own = _callOwn('_argumentAt', const [], [
      type,
      _integer(_literal(first)),
    ]);
    final field = _fieldOf(record, first);
    return _choose(
      field.kind == _Value.managed
          ? _isOfType(field, own)
          : _typeCall('_isSubtype', [_runtimeType(field), own]),
      () => _hasFields(record, type, first + 1),
      () => _flag(false),
    );
  }

  /// [type] with Object? for each argument that every instance of its class
  /// with the static type [own] has.
  DartType _unproven(DartType? own, DartType type) {
    if (own is! InterfaceType || type is! InterfaceType) return type;
    final given = type.element.thisType.asInstanceOf(own.element);
    if (given == null) return type;
    final system = library.typeSystem;
    bool isProven(int i) => given.typeArguments.indexed.any(
      (g) =>
          g.$2.element == type.element.typeParameters[i] &&
          system.isSubtypeOf(own.typeArguments[g.$1], type.typeArguments[i]),
    );
    return type.element.instantiate(
      typeArguments: [
        for (final (i, t) in type.typeArguments.indexed)
          isProven(i) ? library.typeProvider.objectQuestionType : t,
      ],
      nullabilitySuffix: type.nullabilitySuffix,
    );
  }

  /// Whether an instance of the closed type [own] can have the type [type].
  bool _canHave(DartType own, DartType type) =>
      library.typeSystem.isSubtypeOf(own, sources._closureOf(type));

  /// Tells whether an instance of a class has [type]: no, yes, or as the types
  /// that it holds tell, which are those of that class.
  Object Function(_Class c) _instanceAnswers(DartType type) {
    final Object Function(_Class) partly;
    if (type.isDartAsyncFutureOr) {
      final ways = _waysOf(type).map(_instanceAnswers).toList();
      partly = (c) => ways.any((answer) => answer(c) != false) ? c : false;
    } else if (type is InterfaceType) {
      final shape = _staticShape(type), isOpen = _isOpen(type);
      partly = (c) =>
          _hasShape(c.shape, shape) && (isOpen || _isOpen(sources._typeOf(c)))
          ? c
          : false;
    } else {
      partly = (_) => false;
    }
    return (c) => _isSubtype(sources._boundOf(c), type) ? true : partly(c);
  }

  /// What a value can be to have the [type], which is a FutureOr.
  List<DartType> _waysOf(DartType type) {
    final own = (type as InterfaceType).typeArguments.single;
    return [own, library.typeProvider.futureType(own)];
  }

  /// Whether the object, an instance of [c], has the arguments of [type].
  ValueId _hasArguments(_Class c, ValueId object, InterfaceType type) {
    if (type.isDartAsyncFutureOr) {
      return [
        for (final t in _waysOf(type))
          switch (_instanceAnswers(t)(c)) {
            final bool known => _literal(known ? 1 : 0),
            _ => _hasArguments(c, object, t as InterfaceType),
          },
      ].reduce((a, b) => _define(IntOr(a, b)));
    }
    final own = sources._typeOf(c).asInstanceOf(type.element)!.typeArguments;
    ValueId? all;
    for (final (i, wanted) in type.typeArguments.indexed) {
      if (library.typeSystem.isSubtypeOf(own[i], wanted)) continue;
      final given = _viewing(c, object, () => _typeWord(own[i]));
      final test = _isSubtypeWord(given, wanted);
      all = all == null ? test : _define(IntAnd(all, test));
    }
    return all ?? _literal(1);
  }

  /// A function is an instance of its function type and its supertypes only.
  ValueId _isFunction(_Typed value, _Functions kind, DartType type) {
    if (kind.nullable) {
      return _choose(
        _define(IsNull(value.word)),
        () => _flag(library.typeSystem.isNullable(type)),
        () => _boolean(_isFunction(value, kind.nonNull, type)),
      ).word;
    }
    if (type case InterfaceType(
      isDartAsyncFutureOr: true,
      :final typeArguments,
    )) {
      return _hasType(value, typeArguments.single);
    }
    if (type is! FunctionType && !type.isDartCoreFunction) return _literal(0);
    ValueId matches(_Builder f, ValueId object, DartType type) {
      final targets = f._targetsOf(kind), system = library.typeSystem;
      final isOpen = _isOpen(type), canBe = sources._instancesOf(type);
      Object answer(_Target t) {
        final own = f._typeOfTarget(t);
        return system.isSubtypeOf(own, type)
            ? true
            : (isOpen || _isOpen(own)) && canBe(own)
            ? t
            : false;
      }

      final answers = [for (final t in targets) (t.tag, answer(t))];
      // Then what tells the type of a function serves all tests.
      if (answers.where((a) => a.$2 is _Target).length > _few) {
        final own = f._runtimeType(_Typed.of(kind, object), isShown: false);
        return f._isSubtypeWord(own.word, type);
      }
      return f._matching(
        answers,
        () => f._define(ClassTag(object)),
        (t) => f._isSubtypeWord(
          f._viewing(
            t as _Target,
            object,
            () => f._typeWord(f._typeOfTarget(t)),
          ),
          type,
        ),
      );
    }

    if (!kind.isOpen) return matches(this, value.word, type);
    return _deferFor(
      [type],
      (types) => Declaration(
        library: 'dartc:types',
        name: '${kind.key} is ${_typeKey(types.single)}',
      ),
      [value],
      _Value.boolean,
      (f, words, types) =>
          f._boolean(matches(f, words.single.word, types.single)),
    ).word;
  }

  /// An instance that can be of a class not known yet is tested by a
  /// function that is built when all are.
  ValueId _isInstance(_Typed value, _Instances kind, DartType type) {
    if (!_sharesValues(kind, _declared(type))) {
      return kind.nullable && library.typeSystem.isNullable(type)
          ? _define(IsNull(value.word))
          : _literal(0);
    }
    if (kind.types.isNotEmpty) {
      return _deferFor(
        [type],
        (types) => Declaration(
          library: 'dartc:types',
          name: '${kind.key} is ${_typeKey(types.single)}',
        ),
        [value],
        _Value.boolean,
        (f, words, types) => f._boolean(
          f._isInstance(words.single, f.objects.whole(kind), types.single),
        ),
      ).word;
    }
    ValueId matches() {
      final answer = _instanceAnswers(type);
      final answers = [for (final c in kind.classes) (c.tag, answer(c))];
      final asked = answers.map((a) => a.$2).whereType<_Class>().toList();
      // Then what tells the arguments of a class serves all tests.
      if (asked.length > _few && !type.isDartAsyncFutureOr) {
        return _isOneWithArguments(value, type as InterfaceType, asked, {
          for (final (tag, a) in answers)
            if (a is bool) tag: a,
        });
      }
      return _matching(
        answers,
        () => _define(ClassTag(value.word)),
        (c) => _hasArguments(c as _Class, value.word, type as InterfaceType),
      );
    }

    if (!kind.nullable) return matches();
    final none = library.typeSystem.isNullable(type);
    return _choose(
      _define(IsNull(value.word)),
      () => _flag(none),
      () => _boolean(matches()),
    ).word;
  }

  /// Whether [value] has [type], which its arguments tell for the classes
  /// [asked] and [known] for the tags of the others.
  ValueId _isOneWithArguments(
    _Typed value,
    InterfaceType type,
    List<_Class> asked,
    Map<int, bool> known,
  ) {
    final tag = _define(ClassTag(value.word));
    final system = library.typeSystem;
    final top = library.typeProvider.objectQuestionType;
    return _choose(
      _anyOf(tag, {
        ...known.map((tag, _) => MapEntry(tag, false)),
        for (final c in asked) c.tag: true,
      }),
      () => _boolean(
        [
          for (final (i, wanted) in type.typeArguments.indexed)
            if (!system.isSubtypeOf(top, wanted))
              _isSubtypeWord(
                _argumentWord(
                  .of(_Instances(asked), value.word),
                  type.element,
                  i,
                ),
                wanted,
              ),
        ].fold(_literal(1), (a, b) => _define(IntAnd(a, b))),
      ),
      () => _boolean(_anyOf(tag, known)),
    ).word;
  }

  /// Whether the case for a tag says so, or what [ask] finds for another
  /// answer than yes and no.
  ValueId _matching(
    List<(int, Object)> cases,
    ValueId Function() readTag,
    ValueId Function(Object answer) ask,
  ) {
    if (cases.every((c) => c.$2 is bool)) {
      return _matchTags(
        {for (final (tag, _) in cases) tag},
        readTag,
        {
          for (final (tag, answer) in cases)
            if (answer == true) tag,
        },
      ).word;
    }
    return _selectByTag(
      cases,
      readTag,
      (answer, _, _) => answer is bool ? _flag(answer) : _boolean(ask(answer)),
    ).word;
  }

  /// Whether [word] is one of the keys of [answers] that say so. It is always
  /// one of the keys.
  ValueId _anyOf(ValueId word, Map<int, bool> answers) =>
      _matchTags(answers.keys.toSet(), () => word, {
        for (final MapEntry(:key, :value) in answers.entries)
          if (value) key,
      }).word;

  _Typed _matchTags(
    Set<int> tags,
    ValueId Function() readTag,
    Set<int> accepted,
  ) {
    if (accepted.isEmpty || accepted.length == tags.length) {
      return _flag(accepted.isNotEmpty);
    }
    final word = readTag();
    bool free(int tag) => !tags.contains(tag);
    final yes = sources._tags.ranges(accepted, free);
    // The other tags take at least one range.
    if (yes.length > 1) {
      final no = sources._tags.ranges(tags.difference(accepted), free);
      if (no.length < yes.length) {
        return _boolean(_define(_isZero(_isWithin(word, no))));
      }
    }
    return _boolean(_isWithin(word, yes));
  }

  /// Whether a general word holds an instance of [type]. Only the closed
  /// program's classes can have instances, so the test lists every one.
  ValueId _isGeneral(_Typed value, DartType type) {
    final word = value.word;
    if (type.isDartCoreObject) return _define(_isZero(_define(IsNull(word))));
    if (type is RecordType) return _isBoxed(word, type);
    if (_isOpen(type) &&
        (type is TypeParameterType || type.isDartAsyncFutureOr)) {
      final own = _runtimeType(.of(_Value.managed, word), isShown: false);
      return _isSubtypeWord(own.word, type);
    }
    final function = type is FunctionType || type.isDartCoreFunction;
    if (type is! InterfaceType && type is! NeverType && !function) {
      throw const _OutsideSlice();
    }
    // [FutureOr](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L21931-L21957)
    if (type.isDartAsyncFutureOr) {
      final self = _Typed.of(_Value.managed, word);
      return [
        // Its null can be its own.
        if (library.typeSystem.isNullable(type)) _define(IsNull(word)),
        for (final t in _waysOf(type)) _hasType(self, t),
      ].reduce((a, b) => _define(IntOr(a, b)));
    }
    if (!function &&
        (type is! InterfaceType ||
            !type.isDartCoreRecord && !objects.isOpen(type.element))) {
      return _isOneOf(value, type, objects.declared(type)?.classes ?? const []);
    }
    return _deferFor(
      [type],
      (types) => Declaration(
        library: 'dartc:types',
        name: 'is ${_typeKey(types.single)}',
      ),
      [.of(_Value.managed, word)],
      _Value.boolean,
      (f, words, types) => f._boolean(
        f._isOneOf(
          words.single,
          types.single,
          function
              ? const []
              : f.objects.within(f._plain(types.single as InterfaceType)),
        ),
      ),
    ).word;
  }

  InterfaceType _plain(InterfaceType type) =>
      library.typeSystem.promoteToNonNull(_staticShape(type)) as InterfaceType;

  /// The class tag of a general word. Only null, an int and a bool are no
  /// objects, which have theirs in memory.
  ValueId _tagOf(_Typed value) {
    final types = library.typeProvider, own = value.type?.extensionTypeErasure;
    final isObject =
        own != null &&
        ![
          types.nullType,
          types.intType,
          types.boolType,
        ].any((t) => _canHave(t, own));
    return _define(
      isObject ? ClassTag(value.word) : ValueTag(value.word, _tags),
    );
  }

  ValueId _isOneOf(_Typed value, DartType type, List<_Class> classes) {
    final provider = library.typeProvider, tags = _tags;
    bool fits(DartType source) => library.typeSystem.isSubtypeOf(source, type);
    final functions = [
      for (final t in closures.within(type)) (t.tag, _typeOfTarget(t)),
    ];
    final answer = _instanceAnswers(type);
    final answers = [for (final c in classes) (c.tag, answer(c))];
    final accepted = [
      if (fits(provider.nullType)) tags.none,
      if (fits(provider.intType)) tags.integer,
      if (fits(provider.doubleType)) tags.floating,
      if (fits(provider.boolType)) tags.boolean,
      if (fits(provider.stringType)) ...[tags.narrow, tags.wide],
      if (type.isDartCoreRecord)
        for (final box in sources._madeBoxes) box.tag,
      for (final (tag, own) in functions)
        if (fits(own)) tag,
      for (final (tag, answer) in answers)
        if (answer == true) tag,
    ];
    final asked = [
      for (final (own, tag) in [
        (provider.intType, tags.integer),
        (provider.doubleType, tags.floating),
        (provider.boolType, tags.boolean),
        (provider.stringType, tags.narrow),
        (provider.stringType, tags.wide),
      ])
        if (_isOpen(type) && !fits(own) && _canHave(own, type)) tag,
      for (final (tag, own) in functions)
        if (!fits(own) && (_isOpen(own) || _isOpen(type))) tag,
      for (final (tag, answer) in answers)
        if (answer is _Class) tag,
    ];
    if (accepted.isEmpty && asked.isEmpty) return _literal(0);
    final tag = _tagOf(value);
    // A function that is never a general word leaves its tag free here.
    ValueId isAmong(List<int> tags) => _isWithin(
      tag,
      sources._ask(() {
        final general = {for (final t in closures.opened) t.tag};
        return sources._tags.ranges(
          tags,
          (tag) => _Tags.isFunction(tag) && !general.contains(tag),
        );
      }),
    );
    ValueId known() => accepted.isEmpty ? _literal(0) : isAmong(accepted);
    if (asked.isEmpty) return known();
    return _choose(
      isAmong(asked),
      () => _boolean(
        _isSubtypeWord(
          _runtimeType(.of(_Value.managed, value.word), isShown: false).word,
          type,
        ),
      ),
      () => _boolean(known()),
    ).word;
  }
}
