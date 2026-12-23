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
    if (_coreType(kind) case final core?) return _typeValue(core);
    if (kind == _Value.nullValue) {
      return _typeValue(library.typeProvider.nullType);
    }
    return switch (kind) {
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
      _Functions(nullable: false, :final targets) => _selectByTag(
        [for (final t in targets) (t.tag, t)],
        () => _define(ClassTag(value.word)),
        (t, _, _) {
          final own = _typeOfTarget(t);
          return _isOpen(own)
              ? _viewing(t, value.word, () => _typeOfWord(_typeWord(own)))
              : _typeValue(own, t.element);
        },
      ),
      _Instances(:final classes, types: [], nullable: false) => _typeOfOne(
        value.word,
        {
          for (final c in classes)
            c: isShown ? _shownOf(c) : sources._typeOf(c),
        },
      ),
      final _Record record when !record.nullable => _recordType(
        value,
        record,
        isShown: isShown,
      ),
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

  /// The type of [object], which each class that it can have tells.
  _Typed _typeOfOne(ValueId object, Map<_Class, DartType> types) {
    final tag = _define(ClassTag(object));
    final closed = {
      for (final MapEntry(key: c, value: type) in types.entries)
        if (!_isOpen(type)) c.tag: type,
    };
    final first = closed.keys.firstOrNull ?? 0;
    final last = closed.keys.lastOrNull ?? 0;
    // A comparison with a jump and the address of a type take three words.
    final hasTable = closed.length > _few && last - first < 3 * closed.length;
    _Typed select() => _selectByTag(
      [
        for (final MapEntry(key: c, value: type) in types.entries)
          if (_isOpen(type) || !hasTable)
            (c.tag, (_isOpen(type) ? c : null, type)),
      ],
      () => tag,
      (answer, _, _) {
        final (c, type) = answer;
        return c == null
            ? _typeValue(type)
            : _viewing(c, object, () => _typeOfWord(_typeWord(type)));
      },
    );
    if (!hasTable) return select();
    final slots = _slotsOf(sources._anyType);
    final table = sources._constantSlots(slots, [
      for (var t = first; t <= last; t++)
        closed[t] == null ? _bits(0) : sources._typeObject(closed[t]!, library),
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

  /// A record has the types of its fields.
  _Typed _recordType(_Typed value, _Record kind, {required bool isShown}) {
    final provider = library.typeProvider;
    final shape = recordType(
      List.filled(kind.positional, provider.objectType),
      {for (final name in kind.names) name: provider.objectType},
    );
    final (:form, arguments: _, bound: _, isNullable: _) = sources._shapedType(
      shape,
      const [],
    );
    return _callOwn('_madeType', const [], [
      _object(form, objects.own('_TypeForm', const [])),
      _filledList('_UnmodifiableList', sources._anyType, [
        for (final (i, _) in kind.fields.indexed)
          _runtimeType(_fieldOf(value, i), isShown: isShown),
      ]),
      _flag(false),
    ]);
  }
}
