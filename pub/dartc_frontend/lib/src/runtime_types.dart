part of '../dartc_frontend.dart';

/// Types as values.
extension on _Builder {
  /// The object for [type].
  _Typed _typeValue(DartType type) {
    type = scope.resolve(type);
    return type.isOpen
        ? _typeOfWord(_typeWord(type))
        : _object(sources._typeObject(type), sources._typeClass);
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

  /// Which operations on types the libraries need once all uses are known.
  _Typed _typeFeature(String name) => _defer(
    Declaration(library: 'dartc:general', name: name),
    const [],
    _Value.boolean,
    (f, _) => f._flag(switch (name) {
      'hasGenericFunctions' => f.sources._hasGenericFunctions,
      'hasFutureOr' => f.sources._hasFutureOr,
      _ => f.sources._describesTypes,
    }),
  );

  /// The class of [value] with its type arguments, as Object.runtimeType
  /// gives it if it [isShown]. Otherwise it can be one that the libraries keep
  /// to themselves.
  _Typed _runtimeType(_Typed value, {bool isShown = true}) {
    value = _outOfAddress(value);
    final kind = value.kind, how = isShown ? 'runtimeType' : 'type';
    final type = kind is _Record
        ? sources._onlyType(kind, isShown, settled: false)
        : _coreType(kind);
    if (type != null) return _typeValue(type);
    return switch (kind) {
      final _Numbers numbers => _perNumber(
        value,
        numbers,
        (single) => _typeValue(_coreType(single.kind)!),
      ),
      _Instances(nullable: true) ||
      _Functions(nullable: true) ||
      _Record(nullable: true) ||
      _Value.optionalString ||
      _Value.optionalBoolean => _choose(
        _isNull(value)!,
        () => _typeValue(model.nullType),
        () => _runtimeType(_present(value, model.objectType), isShown: isShown),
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
        {for (final c in classes) c: isShown ? _shownOf(c) : _testedOf(c)},
      ),
      final _Record record => _defer(
        Declaration(library: 'dartc:members', name: '${kind.key}.$how'),
        [value],
        sources._typeKind,
        (f, words) =>
            f._knownRecordType(words.single, record, isShown) ??
            f._recordType(
              words.single,
              record,
              (field) => f._runtimeType(field, isShown: isShown),
            ),
      ),
      _ => () {
        sources._typesShown.add(isShown);
        sources._asksRecords = true;
        return _anyRuntimeType(value, _flag(isShown));
      }(),
    };
  }

  /// [_runtimeType] of any [value], where a boolean tells whether it [isShown].
  /// Records are most of the code, and only their fields can ask for that.
  _Typed _anyRuntimeType(_Typed value, _Typed isShown) => switch (value.kind) {
    final _Record record when !record.nullable => _recordType(
      value,
      record,
      (field) => _anyRuntimeType(field, isShown),
    ),
    _Instances(nullable: false) => _choose(
      isShown.word,
      () => _runtimeType(value),
      () => _runtimeType(value, isShown: false),
    ),
    final kind when _coreType(kind) != null => _runtimeType(value),
    _Functions(nullable: false) => _runtimeType(value),
    _ => _defer(
      const Declaration(library: 'dartc:members', name: 'any.runtimeType'),
      [_toGeneral(value), isShown],
      sources._typeKind,
      (f, words) {
        final ways = f.sources._ask(f.sources._typesShown.toList);
        final shown = ways.length == 1 ? f._flag(ways.single) : words.last;
        _Typed of(_Typed single) => ways.length == 1
            ? f._runtimeType(single, isShown: ways.single)
            : f._anyRuntimeType(single, words.last);
        // A type test can see a private implementation where runtimeType
        // shows a public class. Share the constant only if both agree.
        DartType? known(_RecordBox box) {
          final made = f.sources._madeAs(box);
          final type = f.sources._onlyType(made, ways.first);
          if (ways.length == 1 || type == null) return type;
          return type == f.sources._onlyType(made, ways.last) ? type : null;
        }

        final value = words.first.word;
        f._perFamily(
          value,
          of,
          admits: f.sources._needsRecordTypes
              ? null
              : (c) => !c.type.isDartCoreRecord,
          record: () {
            final boxes = f.sources._madeBoxes;
            if (boxes._sharesRecords) {
              final types = [for (final box in boxes) ?known(box)];
              if (types.length < boxes.length) {
                return f._callOwn('_recordType', const [], [
                  words.first,
                  shown,
                ]);
              }
              return f._typeOfWord(
                f._byBox(value, boxes, [
                  for (final t in types) f.sources._typeObject(t).reference!,
                ]),
              );
            }
            return f._perBox(value, boxes, (v, box) {
              final type = known(box);
              return type == null ? of(v) : f._typeValue(type);
            });
          },
        );
        return null;
      },
    ),
  };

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
          c.tag: type.isOpen ? null : sources._typeObject(type),
      },
      (tabled) => _selectByTag(
        [
          for (final MapEntry(key: c, value: type) in types.entries)
            if (!tabled.contains(c.tag))
              (c.tag, (type.isOpen ? c : null, type)),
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
    if (!types.values.any((t) => t.isOpen)) return type;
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
        for (final (_, type) in byFields) sources._typeObject(type).reference!,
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
    final open = distinct.where((t) => t.isOpen);
    var compared = 0;
    for (final (i, (_, type)) in types.indexed) {
      if (i == 0 || type != types[i - 1].$2) compared += comparison;
    }
    compared += (distinct.length - open.length) * constant;
    compared += open.where((t) => t is! TypeParameterType).length * made;
    // The code that takes a type from a table, and that puts types into it.
    final code = (open.isEmpty ? 100 : 500) + types.length * (place - gap);
    final first = types.first.$1, last = types.last.$1;
    final tags = sources._tags;
    return sources
        ._ask(() => [gap * tags.count(first, last) + code < compared])
        .single;
  }

  /// [type] with the numbers of the fields that hold them in the instances of
  /// [c] for the type parameters of [c].
  DartType _byFields(_Reified c, DartType type) {
    if (!type.isOpen) return type;
    final named = type.variables;
    final held = [
      for (final (i, p) in c.parameters.take(c.arguments.length).indexed)
        for (final v in [p.held, if (c.arguments[i].isAny) p.held.any])
          if (named.contains(v)) (i, v),
    ];
    return substitute(
      type,
      [for (final (_, p) in held) p],
      [for (final (i, _) in held) sources._number(sources._slotOf(c, i)).type],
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
    if (_allBySteps(words) case final symbols?) {
      final table = sources._tableOf(ConstantTable(words.keys, symbols));
      return .of(
        sources._declared(type)!,
        _define(SelectedConstant(tag, table)),
      );
    }
    final runs = _denseRuns([
      for (final MapEntry(key: tag, value: word) in words.entries)
        if (word != null) tag,
    ]);
    if (runs.isEmpty) return select(const {});
    final slots = _slotsOf(type);
    _Typed read(List<int> run) => _readTagRun(slots, tag, run, words);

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

  /// Reads a dense run of tags. Gaps between them have an unused slot.
  _Typed _readTagRun(
    _Storage slots,
    ValueId tag,
    List<int> run,
    Map<int, _Word?> words,
  ) {
    final [first, ..., last] = run;
    final table = sources._constantSlots(slots, [
      for (var t = first; t <= last; t++) words[t] ?? _bits(0),
    ]);
    final base = _define(ConstantReference(table.reference!));
    return _readSlot(slots, base, _define(IntSubtract(tag, _tagNumber(first))));
  }

  /// The symbols of [words] if no tag between them is missing. A place of a
  /// table for all then takes less than a comparison with its jump.
  static List<String>? _allBySteps(Map<int, _Word?> words) {
    if (words.length < 3) return null;
    final symbols = [for (final word in words.values) ?word?.reference];
    final distance = words.keys.last - words.keys.first;
    return symbols.length == words.length && distance == words.length - 1
        ? symbols
        : null;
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

  /// The type of [c] as far as a test of an object needs it. The tags alone
  /// tell which types a plain class has, so it keeps no type for that.
  DartType _testedOf(_Class c) =>
      _isTold(c) ? model.objectType : sources._typeOf(c);

  /// Whether no type argument tells instances of [c] apart, nor those of a
  /// supertype.
  bool _isTold(_Class c) {
    final type = sources._typeOf(c);
    final known = sources._known;
    // Only types that all of a program was there for say which objects have them.
    if (known.isNotEmpty && !known.contains('told ${c.tag}')) return false;
    return type.typeArguments.isEmpty &&
        type.allSupertypes.every((t) => t.typeArguments.isEmpty);
  }

  /// The type of the objects of [t], as far as it is known.
  DartType _typeOfTarget(_Target t) => scope.resolve(sources._targetType(t));

  /// Select a constant if only a few combinations of field types are
  /// possible. Each choice wraps the ones before it. Build no branches until
  /// we know the product fits, or we would still need the general case.
  _Typed? _knownRecordType(_Typed value, _Record kind, bool isShown) {
    // Where the program already builds types, reusing that code is smaller.
    if (sources._describesTypes) return null;
    var count = 1;
    final types = <DartType>[];
    _Typed Function() build = () => _typeValue(sources._ofFields(kind, types));
    for (final (i, own) in kind.fields.indexed) {
      final type = sources._onlyType(own, isShown);
      types.add(type ?? model.nullType);
      if (type != null) continue;
      final field = _fieldOf(value, i), next = build;
      _Typed use(DartType type) {
        types[i] = type;
        return next();
      }

      if (own is _Numbers) {
        count *= own.none && own.integer && own.floating ? 3 : 2;
        build = () =>
            _perNumber(field, own, (single) => use(_coreType(single.kind)!));
      } else {
        if (own == _Value.managed) return null;
        final nullable = _admitsNull(own);
        final _Typed Function() present;
        if (own is _Instances) {
          final classes = objects.all(own);
          if (classes.isEmpty) return null;
          count *= classes.length + (nullable ? 1 : 0);
          if (count > _few) return null;
          final choices = <(int, DartType)>[];
          for (final c in classes) {
            final type = isShown ? _shownOf(c) : sources._typeOf(c);
            if (type.isOpen) return null;
            choices.add((c.tag, type));
          }
          present = () => _selectByTag(
            choices,
            () => _define(ClassTag(field.word)),
            (type, _, _) => use(type),
          );
        } else {
          if (!nullable) return null;
          final some = _present(field, model.objectType);
          final type = sources._onlyType(some.kind, isShown);
          if (type == null) return null;
          count *= 2;
          present = () => use(type);
        }
        build = nullable
            ? () => _choose(_isNull(field)!, () => use(model.nullType), present)
            : present;
      }
      if (count > _few) return null;
    }
    return build();
  }

  _Typed _formObject(_Word form) =>
      _object(form, objects.own('_TypeForm', const []));

  /// A record has the types of its fields, which [typeOf] gives.
  _Typed _recordType(
    _Typed value,
    _Record kind,
    _Typed Function(_Typed field) typeOf,
  ) => _madeType(_formObject(sources._formOf(kind)), [
    for (final (i, _) in kind.fields.indexed) typeOf(_fieldOf(value, i)),
  ]);
}

extension on LibraryMir {
  DartType _targetType(_Target t) => substitute(t.type, [
    for (final (i, a) in t.arguments.indexed)
      a.isAny ? t.parameters[i].own.any : t.parameters[i].own,
  ], _argumentsOf(t));

  /// The type of every value of [kind]. Until dispatch is [settled], an open
  /// set of receivers or functions may still gain another member.
  DartType? _onlyType(_Kind kind, bool isShown, {bool settled = true}) {
    if (kind is _Instances && !kind.nullable) {
      if (!settled && kind.types.isNotEmpty) return null;
      final c = _objects.all(kind).singleOrNull;
      if (c == null) return null;
      final type = _typeOf(c);
      if (type.isOpen) return null;
      return isShown ? _publicType(type) ?? type : type;
    }
    if (kind is _Functions && !kind.nullable) {
      if (!settled && kind.isOpen) return null;
      final targets = kind.isOpen ? _closures.within(kind.type!) : kind.targets;
      final t = targets.singleOrNull;
      if (t == null) return null;
      final type = _targetType(t);
      return type.isOpen ? null : type;
    }
    if (kind is! _Record || kind.nullable) return _coreType(kind);
    final types = <DartType>[];
    for (final field in kind.fields) {
      final type = _onlyType(field, isShown, settled: settled);
      if (type == null) return null;
      types.add(type);
    }
    return _ofFields(kind, types);
  }

  RecordType _ofFields(_Record kind, List<DartType> types) =>
      model.recordType(types.sublist(0, kind.positional), {
        for (final (i, name) in kind.names.indexed)
          name: types[kind.positional + i],
      });

  bool get _needsRecordTypes => _isSo('asksRecords');

  /// What the types of all records with the shape of [kind] have in common.
  _Word _formOf(_Record kind) {
    final shape = model.recordType(
      List.filled(kind.positional, model.objectType),
      {for (final name in kind.names) name: model.objectType},
    );
    return _shapedType(shape, const []).form;
  }
}
