part of '../dartc_frontend.dart';

/// Types as values.
extension on _Builder {
  /// The object for [type].
  _Typed _typeValue(DartType type) {
    type = scope.resolve(type);
    return _isOpen(type)
        ? _typeOfWord(_typeWord(type))
        : _object(sources._typeObject(type, library), sources._typeClass);
  }

  /// The text of [type]. A program that makes types can describe any, and
  /// another has the text behind the fields of each.
  _Typed _describedText(_Typed type) =>
      _defer(_typeTextGeneral, [type], _Value.string, (f, words) {
        if (f.sources._describesTypes) {
          return f._callOwn('_describeType', const [], [
            ...words,
            f._integer(f._literal(0)),
          ]);
        }
        final text = ReadField(words.single.word, _textSlot, reference: true);
        return .of(_Value.string, f._define(text));
      });

  /// Whether the types of generic functions are compared. Without any, the
  /// code for that goes away.
  _Typed _hasGenericFunctions() => _defer(
    _genericFunctionsGeneral,
    const [],
    _Value.boolean,
    (f, _) => f._flag(f.sources._hasGenericFunctions),
  );

  /// Whether a type at run time can be a FutureOr, as above.
  _Typed _hasFutureOr() => _defer(
    _futureOrGeneral,
    const [],
    _Value.boolean,
    (f, _) => f._flag(f.sources._hasFutureOr),
  );

  /// The class of [value] with its type arguments, as Object.runtimeType
  /// gives it if it [isShown]. Otherwise it can be one that the libraries keep
  /// to themselves.
  _Typed _runtimeType(_Typed value, {bool isShown = true}) {
    final kind = value.kind, how = isShown ? 'runtimeType' : 'type';
    if (_onlyType(kind) case final type?) return _typeValue(type);
    return switch (kind) {
      _Record(nullable: true) ||
      _Value.optionalString ||
      _Value.optionalBoolean => _choose(
        _isNull(value)!,
        () => _typeValue(library.typeProvider.nullType),
        () => _runtimeType(
          _present(value, library.typeProvider.objectType),
          isShown: isShown,
        ),
      ),
      _Functions(nullable: false, isOpen: true) => _defer(
        Declaration(library: 'dartc:functions', name: '${kind.key}.$how'),
        [value],
        sources._typeKind,
        (f, words) =>
            f._runtimeType(words.single.as(_Functions(f._targetsOf(kind)))),
      ),
      _Instances(types: [_, ...], nullable: false) => _defer(
        Declaration(library: 'dartc:members', name: '${kind.key}.$how'),
        [value],
        sources._typeKind,
        (f, words) => f._runtimeType(
          words.single.as(f.objects.whole(kind)),
          isShown: isShown,
        ),
      ),
      _Functions(targets: [], nullable: false) ||
      _Instances(classes: [], types: [], nullable: false) => _unreachable(),
      _Functions(nullable: false, :final targets) => _typeOfOne(value.word, {
        for (final t in targets) t: _typeOfTarget(t),
      }),
      _Instances(:final classes, types: [], nullable: false) => _typeOfOne(
        value.word,
        {
          for (final c in classes)
            c: isShown ? _shownOf(c) : sources._typeOf(c),
        },
      ),
      final _Record record => _recordType(value, record, isShown: isShown),
      _ => _defer(
        Declaration(library: 'dartc:members', name: 'any.$how'),
        [_toGeneral(value)],
        sources._typeKind,
        (f, words) {
          f._perFamily(
            words.single.word,
            (single) => f._runtimeType(single, isShown: isShown),
          );
          return null;
        },
      ),
    };
  }

  /// The type of [object], which each class or function that it can be of
  /// tells.
  _Typed _typeOfOne(ValueId object, Map<_Reified, DartType> types) {
    if (_typeInTable(object, types) case final type?) return type;
    final tag = _define(ClassTag(object));
    return _tellByTag(
      sources._anyType,
      tag,
      {
        for (final MapEntry(key: c, value: type) in types.entries)
          c.tag: _isOpen(type) ? null : sources._typeObject(type, library),
      },
      (tabled) => _selectByTag(
        [
          for (final MapEntry(key: c, value: type) in types.entries)
            if (!tabled.contains(c.tag))
              (c.tag, (_isOpen(type) ? c : null, type)),
        ],
        () => tag,
        (answer, _, _) {
          final (c, type) = answer;
          return c == null
              ? _typeValue(type)
              : _viewing(c, object, () => _typeOfWord(_typeWord(type)));
        },
      ),
    );
  }

  /// The type among [types] for the class or function of [object] from a table
  /// by tag, or null if comparisons of tags take less.
  _Typed? _typeInTable(ValueId object, Map<_Reified, DartType> types) {
    final table = _typeTable(types);
    if (table == null) return null;
    final type = _typeAt(table, object);
    if (!types.values.any(_isOpen)) return type;
    return _callOwn('_typeWithin', const [], [type, _typeFields(object)]);
  }

  /// The table of [types] by tag, or null if comparisons of tags take less. A
  /// type that names type parameters is there with the numbers of the fields
  /// that hold them.
  Declaration? _typeTable(Map<_Reified, DartType> types) {
    if (types.length <= _few) return null;
    final byFields = [
      for (final MapEntry(key: c, value: type) in types.entries)
        (c.tag, _byFields(c, type)),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    if (!_isSmallerTable(byFields)) return null;
    return sources._tableOf(
      ConstantTable(byFields.map((t) => t.$1), [
        for (final (_, type) in byFields)
          sources._typeObject(type, library).reference!,
      ]),
    );
  }

  _Typed _typeAt(Declaration table, ValueId object) =>
      _typeOfWord(_define(SelectedConstant(_define(ClassTag(object)), table)));

  /// The fields of [object] as the library reads those that hold types.
  _Typed _typeFields(ValueId object) =>
      _Typed.of(_slotsOf(sources._anyType), object);

  /// Whether a table of [types] by tag has fewer bytes than what [_typeOfOne]
  /// makes without it. Other tables use most of the gaps.
  bool _isSmallerTable(List<(int, DartType)> types) {
    const place = 4, gap = 1, comparison = 10, constant = 6, made = 120;
    final distinct = {for (final (_, type) in types) type};
    final open = distinct.where(_isOpen);
    var compared = 0;
    for (final (i, (_, type)) in types.indexed) {
      if (i == 0 || type != types[i - 1].$2) compared += comparison;
    }
    compared += (distinct.length - open.length) * constant;
    compared += open.where((t) => t is! TypeParameterType).length * made;
    // The code that takes a type from a table, and that puts types into it.
    final code = (open.isEmpty ? 100 : 500) + types.length * (place - gap);
    final first = types.first.$1, last = types.last.$1;
    return sources
        ._ask(() => [gap * sources._tags.count(first, last) + code < compared])
        .single;
  }

  /// [type] with the numbers of the fields that hold them in the instances of
  /// [c] for the type parameters of [c].
  DartType _byFields(_Reified c, DartType type) {
    if (!_isOpen(type)) return type;
    final named = variablesOf(type).toSet();
    final held = [
      for (final (i, p) in c.parameters.take(c.arguments.length).indexed)
        if (named.contains(p.held)) (i, p.held),
    ];
    return substitute(
      type,
      [for (final (_, p) in held) p],
      [
        for (final (i, _) in held)
          sources
              ._number(sources._slotOf(c, i))
              .instantiate(nullabilitySuffix: .none),
      ],
    );
  }

  /// The object of [type] that [words] has for [tag], one of its keys, which
  /// ascend. That can be the index of an enum value too. Tables hold most of
  /// them. [select] tells the others, which are null or alone.
  _Typed _tellByTag(
    DartType type,
    ValueId tag,
    Map<int, _Word?> words,
    _Typed Function(Set<int> tabled) select,
  ) {
    final runs = _denseRuns([
      for (final MapEntry(key: tag, value: word) in words.entries)
        if (word != null) tag,
    ]);
    if (runs.isEmpty) return select(const {});
    final slots = _slotsOf(type);
    _Typed read(List<int> run) {
      final [first, ..., last] = run;
      final table = sources._constantSlots(slots, [
        for (var t = first; t <= last; t++) words[t] ?? _bits(0),
      ]);
      final base = _define(ConstantReference(table.reference!));
      return _readSlot(
        slots,
        base,
        _define(IntSubtract(tag, _tagNumber(first))),
      );
    }

    final kind = sources._declared(type)!,
        tabled = {for (final r in runs) ...r};
    if (tabled.length == words.length && runs.length == 1) {
      return .of(kind, read(runs.single).word);
    }
    final known = runs.fold(
      _null,
      (rest, run) => _choose(
        _isWithin(tag, [(run.first, run.last)]),
        () => read(run),
        () => rest,
      ),
    );
    return _choose(
      _define(IsNull(known.word)),
      () => select(tabled),
      () => .of(kind, known.word),
    );
  }

  /// The longest parts of [tags], which ascend, that a table serves best. A
  /// comparison with a jump and the address of a type take three words.
  List<List<int>> _denseRuns(Iterable<int> tags) {
    final runs = <List<int>>[];
    for (final tag in tags) {
      final run = runs.lastOrNull;
      run != null && tag - run.first < 3 * (run.length + 1)
          ? run.add(tag)
          : runs.add([tag]);
    }
    return runs.where((run) => run.length > _few).toList();
  }

  /// The type that an instance of [c] shows. A representation of the class is
  /// all that it promises, so it names none that no program can.
  InterfaceType _shownOf(_Class c) {
    final type = sources._typeOf(c);
    return _publicType(type) ?? type;
  }

  /// The type of the objects of [t], as far as it is known.
  DartType _typeOfTarget(_Target t) => scope.resolve(
    substitute(t.type, [
      for (final p in t.parameters.take(t.arguments.length)) p.own,
    ], sources._argumentsOf(t)),
  );

  /// The type of every value of [kind], if that alone says it.
  DartType? _onlyType(_Kind kind) {
    if (kind is! _Record || kind.nullable) return _coreType(kind);
    final types = [for (final f in kind.fields) ?_onlyType(f)];
    if (types.length < kind.fields.length) return null;
    return recordType(types.sublist(0, kind.positional), {
      for (final (i, name) in kind.names.indexed)
        name: types[kind.positional + i],
    });
  }

  /// What the types of all records with the shape of [kind] have in common.
  _Typed _recordForm(_Record kind) {
    final provider = library.typeProvider;
    final shape = recordType(
      List.filled(kind.positional, provider.objectType),
      {for (final name in kind.names) name: provider.objectType},
    );
    final form = sources._shapedType(shape, const []).form;
    return _object(form, objects.own('_TypeForm', const []));
  }

  /// A record has the types of its fields.
  _Typed _recordType(_Typed value, _Record kind, {required bool isShown}) {
    return _madeType(_recordForm(kind), [
      for (final (i, _) in kind.fields.indexed)
        _runtimeType(_fieldOf(value, i), isShown: isShown),
    ]);
  }
}
