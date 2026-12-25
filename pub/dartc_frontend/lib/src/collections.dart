part of '../dartc_frontend.dart';

/// Collection literals, and loops over the elements of an object.
/// [Collection literals](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L9893-L10640)
extension on _Builder {
  /// The list of the class [cls] whose first [length] slots are [slots].
  _Typed _newList(
    _Class cls,
    List<DartType> types,
    _Typed slots,
    _Typed length,
  ) => _newObject(cls, {
    for (final field in cls.fields.keys)
      field: field.field.name == '_slots' ? slots : length,
  }, types);

  _Storage _slotsOf(DartType element) {
    final fields = objects.own('_GrowableList', [element]).fields.entries;
    final slots = fields.firstWhere((f) => f.key.field.name == '_slots');
    return slots.value.kind as _Storage;
  }

  _Typed _listLiteral(ListLiteral node) {
    if (node.isConst) return _constant(node.computeConstantValue()?.value);
    final type = scope.resolve(node.staticType!) as InterfaceType;
    final element = type.typeArguments.single;
    final elements = node.elements;
    final first = elements.takeWhile((e) => e is Expression).toList();
    final values = [
      for (final e in first) _evaluated(e as Expression, element),
    ];
    final rest = elements.skip(first.length);
    final sure = elements.whereType<Expression>().length;
    // The room for what is there in any case, and for the first other element
    // if that is a list.
    final spread = sure == 0 ? null : rest.firstOrNull;
    if (spread is! SpreadElement || spread.isNullAware) {
      final list = _filledList(
        '_GrowableList',
        element,
        values,
        room: sure == 0 ? null : _number(sure),
      );
      _addElements(list, type, rest);
      return list;
    }
    final source = _expression(spread.expression);
    final given = _spreadOf(spread, type, source);
    final count = _callOwn('_countOf', const [], [given]);
    final list = _filledList(
      '_GrowableList',
      element,
      values,
      room: _integer(_define(IntAdd(count.word, _literal(sure)))),
    );
    _addSpread(list, type, spread, given);
    _addElements(list, type, rest.skip(1));
    return list;
  }

  /// The list of the class that the libraries call [name], with [room] for as
  /// many elements if that is given and else for the [values] alone.
  _Typed _filledList(
    String name,
    DartType element,
    List<_Typed> values, {
    _Typed? room,
  }) {
    final kind = _slotsOf(element), length = _number(values.length);
    final slots = values.isEmpty && room == null
        ? _createStorage(kind, 'empty', const [])
        : _createStorage(kind, null, [room ?? length]);
    for (final (i, value) in values.indexed) {
      _writeSlot(kind, slots.word, _literal(i), value);
    }
    return _newList(objects.own(name, [element]), [element], slots, length);
  }

  _Typed _createOwn(
    String name,
    List<DartType> types,
    List<_Typed> arguments,
  ) => _instantiate(
    _Routine(objects.ownClass(name).unnamedConstructor!, types),
    arguments,
  );

  _Typed _setOrMapLiteral(SetOrMapLiteral node) {
    if (node.isConst) return _constant(node.computeConstantValue()?.value);
    final type = scope.resolve(node.staticType!) as InterfaceType;
    final types = type.typeArguments;
    final name = node.isMap ? '_HashMap' : '_HashSet';
    final keying = objects.ownClass(name).unnamedConstructor!.formalParameters;
    final result = _createOwn(name, types, keying.map(_default).toList());
    // A table begins with room for four.
    final entries = node.elements.where(
      (e) => e is Expression || e is MapLiteralEntry,
    );
    if (entries.length > 4) {
      _send(result, _message(.method, 'reserve'), [
        (name: null, value: _number(entries.length)),
      ], library.typeProvider.voidType);
    }
    _addElements(result, type, node.elements);
    return result;
  }

  void _addElements(
    _Typed to,
    InterfaceType type,
    Iterable<CollectionElement> elements,
  ) {
    for (final element in elements) {
      _addElement(to, type, element);
    }
  }

  /// Adds what [node] gives to the collection [to] of the class [type].
  void _addElement(_Typed to, InterfaceType type, CollectionElement node) {
    bool leaves(CollectionElement? inner) =>
        inner != null &&
        _normal(() {
              _addElement(to, type, inner);
              return true;
            }) ==
            null;

    switch (node) {
      case final Expression value:
        final [element] = type.typeArguments;
        _send(to, _message(.method, 'add'), [
          (name: null, value: _evaluated(value, element)),
        ], library.typeProvider.voidType);
      case NullAwareElement(:final value):
        final given = _expression(value), absent = _isNull(given);
        final own = library.typeSystem.promoteToNonNull(value.staticType!);
        void present() => _send(to, _message(.method, 'add'), [
          (name: null, value: _present(given, own)),
        ], library.typeProvider.voidType);
        _unless(absent, node, present);
      case MapLiteralEntry():
        _addEntry(to, type, node);
      case SpreadElement():
        _addAll(to, type, node);
      case IfElement():
        _branch(
          node,
          node.expression,
          node.caseClause,
          () => leaves(node.thenElement),
          () => leaves(node.elseElement),
        );
      case ForElement(
            forLoopParts: final ForEachParts parts,
            body: Expression(),
            awaitKeyword: null,
          )
          when type.isDartCoreList:
        // Every trip that comes to an end adds one element.
        _forEach(
          node,
          parts,
          () => leaves(node.body),
          before: (source) {
            if (source.kind case final _Instances kind
                when _ownLists(kind).isNotEmpty) {
              _callOwn('_makeRoom', type.typeArguments, [to, source]);
            }
          },
        );
      case ForElement():
        _for(node, node.forLoopParts, () => leaves(node.body));
      default:
        throw const _OutsideSlice();
    }
  }

  /// Runs [then], a part of [node], if [test] is zero or missing.
  void _unless(ValueId? test, AstNode node, void Function() then) {
    if (test == null) return then();
    final variables = _modified(node), before = _values(variables);
    final skip = _block(), run = _block();
    _current.end = Branch(test, Edge(skip.id), Edge(run.id));
    _current = run;
    final arrives = _normal(() {
      then();
      return true;
    });
    _joinPaths(variables, [
      (skip, before),
      if (arrives != null) (_current, _values(variables)),
    ]);
  }

  void _addEntry(_Typed to, InterfaceType type, MapLiteralEntry node) {
    final [keyType, valueType] = type.typeArguments;
    // A null-aware part leaves out the whole entry, and what follows it is
    // not evaluated.
    void part(
      Expression source,
      DartType type,
      bool isNullAware,
      void Function(_Typed) next,
    ) {
      if (!isNullAware) return next(_evaluated(source, type));
      final given = _expression(source), absent = _isNull(given);
      final own = library.typeSystem.promoteToNonNull(source.staticType!);
      void present() => next(_present(given, own));
      _unless(absent, node, present);
    }

    part(node.key, keyType, node.keyQuestion != null, (key) {
      part(node.value, valueType, node.valueQuestion != null, (value) {
        _put(to, key, value);
      });
    });
  }

  void _put(_Typed map, _Typed key, _Typed value) => _send(
    map,
    _message(.method, '[]='),
    [(name: null, value: key), (name: null, value: value)],
    library.typeProvider.voidType,
  );

  /// [Spreads](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L10203-L10330)
  void _addAll(_Typed to, InterfaceType type, SpreadElement node) {
    final source = _expression(node.expression);
    if (source.kind == _Value.nullValue) return;
    final absent = node.isNullAware ? _isNull(source) : null;
    _unless(
      absent,
      node,
      () => _addSpread(to, type, node, _spreadOf(node, type, source)),
    );
  }

  DartType _typeOf(SpreadElement node) => library.typeSystem.promoteToNonNull(
    scope.resolve(node.expression.staticType!),
  );

  /// [source], which is not null, as what a collection of the class [type] can
  /// go through.
  _Typed _spreadOf(SpreadElement node, InterfaceType type, _Typed source) {
    final provider = library.typeProvider, any = provider.dynamicType;
    final iterated = type.isDartCoreMap
        ? provider.mapType(any, any)
        : provider.iterableDynamicType;
    final own = _typeOf(node);
    return _checked(iterated, _present(source, own), source: own);
  }

  /// Adds what [given] has, which is not null.
  void _addSpread(
    _Typed to,
    InterfaceType type,
    SpreadElement node,
    _Typed given,
  ) {
    final own = _typeOf(node), provider = library.typeProvider;
    if (own is InterfaceType && _isSubtype(own, _spreadType(type))) {
      _send(to, _message(.method, 'addAll'), [
        (name: null, value: given),
      ], provider.voidType);
      return;
    }
    if (type.isDartCoreMap) return _addPairs(to, type, node, given, own);
    final [element] = type.typeArguments;
    _eachOf(node, given, own, (value, from) {
      _send(to, _message(.method, 'add'), [
        (name: null, value: _checked(element, value, source: from)),
      ], provider.voidType);
      return false;
    });
  }

  /// Adds each entry of the map [from], which has the type [own].
  void _addPairs(
    _Typed to,
    InterfaceType type,
    AstNode node,
    _Typed from,
    DartType own,
  ) {
    final provider = library.typeProvider;
    final map = own is InterfaceType
        ? own.asInstanceOf(provider.mapElement)
        : null;
    final given =
        map?.typeArguments ?? [provider.dynamicType, provider.dynamicType];
    final entry = provider.mapElement.library
        .getClass('MapEntry')!
        .instantiate(typeArguments: given, nullabilitySuffix: .none);
    final entries = provider.iterableType(entry);
    final all = _send(from, _message(.getter, 'entries'), const [], entries);
    _eachOf(node, all, entries, (value, _) {
      _Typed part(int i) => _checked(
        type.typeArguments[i],
        _send(
          value,
          _message(.getter, const ['key', 'value'][i]),
          const [],
          given[i],
        ),
        source: given[i],
      );
      _send(to, _message(.method, '[]='), [
        (name: null, value: part(0)),
        (name: null, value: part(1)),
      ], provider.voidType);
      return false;
    });
  }

  /// What the method addAll of a collection of the class [type] takes.
  DartType _spreadType(InterfaceType type) => type.isDartCoreMap
      ? type
      : library.typeProvider.iterableType(type.typeArguments.single);
}

/// [For-in](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L18470-L18560)
extension on _Builder {
  /// Each element is bound to a fresh variable, or goes to a variable that
  /// was there. [before] gets what the loop goes through.
  bool _forEach(
    AstNode node,
    ForEachParts parts,
    bool Function() body, {
    void Function(_Typed source)? before,
  }) {
    final retained = _bindings;
    bool each(_Typed value, DartType type) {
      _bindElement(parts, value, type);
      return body();
    }

    final returns = switch (node) {
      ForStatement(awaitKeyword: _?) ||
      ForElement(awaitKeyword: _?) => _eachEvent(node, parts.iterable, each),
      _ => _each(node, parts.iterable, each, before: before),
    };
    if (!returns) _lastUses(retained);
    _retained?.length = retained;
    return returns;
  }

  /// Runs [body] for each element of [iterable], which has the type [as].
  bool _each(
    AstNode node,
    Expression iterable,
    bool Function(_Typed value, DartType type) body, {
    DartType? as,
    void Function(_Typed source)? before,
  }) {
    final provider = library.typeProvider;
    final own = scope.resolve(iterable.staticType!);
    final source = _checked(
      as ?? provider.iterableDynamicType,
      _expression(iterable),
      source: own,
    );
    before?.call(source);
    return _eachOf(node, source, own, body);
  }

  /// Runs [body] for each element of [source], which has the type [own].
  bool _eachOf(
    AstNode node,
    _Typed source,
    DartType own,
    bool Function(_Typed value, DartType type) body,
  ) {
    final provider = library.typeProvider;
    final element = switch (own) {
      InterfaceType() =>
        own.asInstanceOf(provider.iterableElement)?.typeArguments.single,
      _ => null,
    };
    if (source.kind case final _Instances kind
        when kind.types.isEmpty && _ownLists(kind).length == kind.length) {
      return _readList(node, source, element ?? provider.dynamicType, body);
    }
    if (_mayBeList(own, source.kind)) {
      return _walk(node, source, element ?? provider.dynamicType, body);
    }
    final getter = provider.iterableElement.getGetter('iterator')!;
    final iterator = _send(
      source,
      _message(.getter, 'iterator'),
      const [],
      (getter.returnType as InterfaceType).element.instantiate(
        typeArguments: [element ?? provider.dynamicType],
        nullabilitySuffix: .none,
      ),
    );
    return _loop(
      node,
      () {
        final type = element ?? provider.dynamicType;
        return body(
          _send(iterator, _message(.getter, 'current'), const [], type),
          type,
        );
      },
      () => _decision(
        _send(
          iterator,
          _message(.method, 'moveNext'),
          const [],
          provider.boolType,
        ).word,
      ),
    );
  }

  /// Whether a value of the type [own] can be one of the lists that share their
  /// reads and only the run tells, as [kind] admits others.
  bool _mayBeList(DartType own, _Kind kind) {
    if (own is! InterfaceType ||
        own.asInstanceOf(library.typeProvider.listElement) == null ||
        kind is! _Instances) {
      return false;
    }
    final lists = _ownLists(kind);
    return kind.types.isNotEmpty ||
        lists.isNotEmpty && lists.length < kind.classes.length;
  }

  /// The classes of [kind] that are lists of the libraries.
  List<_Class> _ownLists(_Instances kind) {
    final list = objects.ownClass('_List');
    return [
      for (final c in kind.classes)
        if (c.type.asInstanceOf(list) != null) c,
    ];
  }

  /// Runs [body] for each [element] of [source], which is one of the lists of
  /// the libraries, by an index. What this type of a list tells about how it
  /// holds the elements gets lost in an iterator.
  bool _readList(
    AstNode node,
    _Typed source,
    DartType element,
    bool Function(_Typed value, DartType type) body,
  ) {
    final length = _send(
      source,
      _message(.getter, 'length'),
      const [],
      library.typeProvider.intType,
    );
    final read = (
      access: _Access.method,
      name: '_at',
      library: objects.ownClass('_List').library,
      types: const <DartType>[],
      isOwn: false,
    );
    final index = freshVariable('index');
    _locals[index] = _integer(_literal(0));
    late _Typed at;
    final returns = _loop(
      node,
      () {
        final place = [(name: null, value: at)];
        return body(_send(source, read, place, element), element);
      },
      () {
        at = _locals[index]!;
        final next = _callOwn('_indexAfter', const [], [source, length, at]);
        return _decision((_locals[index] = next).word);
      },
      hidden: [index],
    );
    _locals.remove(index);
    return returns;
  }

  /// Runs [body] for each [element] of [source], which has no iterator if it is
  /// a list, but an index here.
  bool _walk(
    AstNode node,
    _Typed source,
    DartType element,
    bool Function(_Typed value, DartType type) body,
  ) {
    final kind = _declared(element) ?? (throw const _OutsideSlice());
    final types = [element], walk = _callOwn('_startWalk', types, [source]);
    final walked = _fieldOf(walk, 0), length = _fieldOf(walk, 1);
    final index = freshVariable('index');
    _locals[index] = _integer(_literal(0));
    late _Typed value;
    final returns = _loop(
      node,
      // At the end there is no value, whose fields could be read.
      () => body(_as(value, kind).typed(element), element),
      () {
        final place = [walked, length, _locals[index]!];
        final step = _isHeldAlike(element)
            ? _nextHeld(element, place)
            : _callOwn('_nextOf', types, place);
        value = _fieldOf(step, 1);
        return _decision((_locals[index] = _fieldOf(step, 0)).word);
      },
      hidden: [index],
    );
    _locals.remove(index);
    return returns;
  }

  /// What `_nextOf` gives for the arguments [place], if every list holds an
  /// [element] the same way. Then the list need not tell how to read one, and
  /// all elements that are held the same way share this function.
  _Typed _nextHeld(DartType element, List<_Typed> place) {
    final provider = library.typeProvider;
    final type = _isExact(element) ? element : provider.objectQuestionType;
    final list = objects.own('_GrowableList', [element]);
    final slots = _fieldNamed(list, '_slots'), kind = slots.kind as _Storage;
    final result = _Record(2, const [], [_Value.integer, kind.item]);
    final iterator = provider.iterableElement.getGetter('iterator')!.returnType;
    final walked = _withArguments(iterator as InterfaceType, [type]);
    return _defer(
      Declaration(library: 'dartc:types', name: 'next of ${kind.key}'),
      [_knownAs(walked, place.first), ...place.skip(1)],
      result,
      (f, words) {
        final [walked, length, index] = words;
        _Typed step(ValueId next, _Typed value) =>
            _Typed(result, [next, ...f._as(value, kind.item).lanes]);
        _Typed isSame() {
          final now = f._readField(walked.word, _fieldNamed(list, '_length'));
          return f._boolean(f._define(WordEquals(now.word, length.word)));
        }

        final isInside = f._define(IntLess(index.word, length.word));
        return f._choose(
          f._choose(isInside, isSame, () => f._flag(false)).word,
          () {
            final storage = f._readField(walked.word, slots).word;
            return step(
              f._define(IntAdd(index.word, f._literal(1))),
              f._readSlot(kind, storage, index.word),
            );
          },
          () {
            final rest = f._callOwn('_restOf', [type], [walked, length]);
            return step(f._fieldOf(rest, 0).word, f._fieldOf(rest, 1));
          },
        );
      },
    );
  }

  /// Whether all lists with the static type of elements [type] hold them the
  /// same way. A list of a subtype can hold numbers in its own way, and null
  /// in a record as if it were one.
  bool _isHeldAlike(DartType type) {
    final system = library.typeSystem;
    // Whether every value of [t] is an object, which makes one of a record.
    bool isObject(DartType t) =>
        system.isNonNullable(t) &&
        (t is RecordType
            ? _fieldTypes(t).any(isObject)
            : !_isExact(t) && !_admitsScalars(t, library));
    if (!_isExact(type)) {
      return isObject(type) ||
          type is! RecordType && !_admitsScalars(type, library);
    }
    return system.isNonNullable(type) &&
        (type is RecordType
            ? _fieldTypes(type).every(_isHeldAlike)
            : !type.isDartCoreNum);
  }

  void _bindElement(ForEachParts parts, _Typed value, DartType type) {
    switch (parts) {
      case ForEachPartsWithDeclaration(:final loopVariable):
        final v = loopVariable.declaredFragment!.element;
        _initialize(v, _checked(v.type, value, source: type));
      case ForEachPartsWithPattern(:final pattern):
        _destructured(pattern, value);
      case ForEachPartsWithIdentifier(:final identifier):
        final place = switch (identifier.element) {
          final VariableElement v => _variablePlace(v),
          final SetterElement setter when _ownerless(setter) => _globalPlace(
            setter,
            null,
          ),
          final SetterElement setter => _Place(
            setter.formalParameters.single.type,
            () => throw const _OutsideSlice(),
            (value) => _field(_this!, null, setter, value),
          ),
          _ => throw const _OutsideSlice(),
        };
        place.write(_checked(place.type, value, source: type));
    }
  }
}
