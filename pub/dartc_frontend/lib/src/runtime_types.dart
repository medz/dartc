part of '../dartc_frontend.dart';

/// Types as values.
extension on _Builder {
  /// The object for [type], which is that of [function] if given.
  _Typed _typeValue(DartType type, [ExecutableElement? function]) {
    type = scope.resolve(type);
    return _isOpen(type)
        ? _typeOfWord(_typeWord(type))
        : _object(
            sources._typeObject(type, library, function: function),
            sources._knownType,
          );
  }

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
      _Instances(nullable: false, types: []) => _typeOfClasses(
        value.word,
        kind,
        isShown,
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

  /// The type of [object], an instance of one of the classes of [kind], which
  /// is the one that its class shows if [isShown].
  _Typed _typeOfClasses(ValueId object, _Instances kind, bool isShown) {
    // The first of the two ways to be built has its own table until it is
    // built again, as it is when the program creates more classes. Asking
    // through _ask instead costs the compiler 18 KB for the closure.
    sources._typeQuestions.add('$isShown ${kind.key}');
    final isAsked = sources._typeQuestions.contains('${!isShown} ${kind.key}');
    return _typeOfOne(object, {
      for (final c in kind.classes)
        c: isShown ? _shownOf(c) : sources._typeOf(c),
    }, isAsked ? _fewApart(kind.classes) : const {});
  }

  /// The tags that the tables of the types which [classes] show and have do
  /// not hold, so that one table serves as both. These are the classes which
  /// show another type than they have, where a long table has few of them: a
  /// comparison costs a few words, and a second table all of its own.
  Set<int> _fewApart(List<_Class> classes) {
    final closed = <int>[], others = <int>{};
    for (final c in classes) {
      final shown = _shownOf(c), has = sources._typeOf(c);
      if (_isOpen(shown) || _isOpen(has)) continue;
      closed.add(c.tag);
      if (shown != has &&
          sources._typeObject(shown, library).reference !=
              sources._typeObject(has, library).reference) {
        others.add(c.tag);
      }
    }
    final apart = <int>{};
    for (final run in _denseRuns(closed)) {
      final few = [
        for (final tag in run)
          if (others.contains(tag)) tag,
      ];
      if (run.length >= 64 * few.length) apart.addAll(few);
    }
    return apart;
  }

  /// The type of [object], which each class or function that it can be of
  /// tells. No table holds the tags that are [apart].
  _Typed _typeOfOne(
    ValueId object,
    Map<_Reified, DartType> types, [
    Set<int> apart = const {},
  ]) {
    final tag = _define(ClassTag(object));
    ExecutableElement? functionOf(_Reified c) =>
        c is _Target ? c.element : null;
    return _tellByTag(
      sources._anyType,
      tag,
      {
        for (final MapEntry(key: c, value: type) in types.entries)
          c.tag: _isOpen(type) || apart.contains(c.tag)
              ? null
              : sources._typeObject(type, library, function: functionOf(c)),
      },
      (tabled) => _selectByTag(
        [
          for (final MapEntry(key: c, value: type) in types.entries)
            if (!tabled.contains(c.tag))
              (c.tag, (_isOpen(type) ? c : null, type, functionOf(c))),
        ],
        () => tag,
        (answer, _, _) {
          final (c, type, function) = answer;
          return c == null
              ? _typeValue(type, function)
              : _viewing(c, object, () => _typeOfWord(_typeWord(type)));
        },
      ),
    );
  }

  /// The object of [type] that [words] has for [tag], one of its keys, which
  /// ascend. That can be the index of an enum value too. Tables hold most of them. [select] tells the others, which are
  /// null or alone.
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
      return _readSlot(slots, base, _define(IntSubtract(tag, _literal(first))));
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
    return _callOwn('_madeType', const [], [
      _recordForm(kind),
      _filledList('_UnmodifiableList', sources._anyType, [
        for (final (i, _) in kind.fields.indexed)
          _runtimeType(_fieldOf(value, i), isShown: isShown),
      ]),
      _flag(false),
    ]);
  }
}
