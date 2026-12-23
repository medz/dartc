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
        (library: 'dartc:functions', name: '${kind.key}.$how'),
        [value],
        sources._typeKind,
        (f, words) =>
            f._runtimeType(words.single.as(_Functions(f._targetsOf(kind)))),
      ),
      _Instances(types: [_, ...], nullable: false) => _defer(
        (library: 'dartc:members', name: '${kind.key}.$how'),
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
        (library: 'dartc:members', name: 'any.$how'),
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
    final tag = _define(ClassTag(object));
    final closed = {
      for (final MapEntry(key: c, value: type) in types.entries)
        if (!_isOpen(type)) c.tag: (type, c is _Target ? c.element : null),
    };
    final first = closed.keys.firstOrNull ?? 0;
    final last = closed.keys.lastOrNull ?? 0;
    // A comparison with a jump and the address of a type take three words.
    final hasTable = closed.length > _few && last - first < 3 * closed.length;
    _Typed select() => _selectByTag(
      [
        for (final MapEntry(key: c, value: type) in types.entries)
          if (closed[c.tag] == null || !hasTable)
            (c.tag, (_isOpen(type) ? c : null, type, closed[c.tag]?.$2)),
      ],
      () => tag,
      (answer, _, _) {
        final (c, type, function) = answer;
        return c == null
            ? _typeValue(type, function)
            : _viewing(c, object, () => _typeOfWord(_typeWord(type)));
      },
    );
    if (!hasTable) return select();
    final slots = _slotsOf(sources._anyType);
    final table = sources._constantSlots(slots, [
      for (var t = first; t <= last; t++)
        switch (closed[t]) {
          null => _bits(0),
          (final type, final function) => sources._typeObject(
            type,
            library,
            function: function,
          ),
        },
    ]);
    _Typed read(ValueId index) => _typeOfWord(
      _readSlot(
        slots,
        _define(ConstantReference(table.reference!)),
        index,
      ).word,
    );
    final at = _define(IntSubtract(tag, _literal(first)));
    if (closed.length == types.length) return read(at);
    final isInside = _define(IntBelow(at, _literal(last - first + 1)));
    return _choose(isInside, () {
      final known = read(at);
      return _choose(_define(IsNull(known.word)), select, () => known);
    }, select);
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
