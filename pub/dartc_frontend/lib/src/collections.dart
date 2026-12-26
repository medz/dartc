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

  /// Whether [element] of a collection gives one value and is that.
  bool _isValue(Node element) => switch (source.kind(element)) {
    .spread || .nullSpread || .nullAware || .mapEntry => false,
    .branch || .forLoop || .forIn || .awaitForIn => false,
    _ => true,
  };

  _Typed _listLiteral(Node node) {
    final type = scope.resolve(source.type(node)) as InterfaceType;
    final element = type.typeArguments.single;
    final elements = source.all(source.tree.rightPlace(node));
    // The frame keeps each value that is no constant until the list is made,
    // and every call in between tells the collector of all of them. So a long
    // list is made before most of its elements.
    final values = <_Typed>[], seen = <ValueId>{};
    var kept = 0;
    for (final value in elements.takeWhile((e) => kept <= 64 && _isValue(e))) {
      final own = _evaluated(value, element);
      values.add(own);
      // A name gives the same value each time, which can be far back.
      for (final lane in own.lanes) {
        if (seen.add(lane) && !_isFixed(lane)) kept++;
      }
    }
    final rest = elements.skip(values.length);
    final sure = elements.where(_isValue).length;
    // The room for what is there in any case, and for the first other element
    // if that is a list.
    final spread = sure == 0 ? null : rest.firstOrNull;
    if (spread == null || source.kind(spread) != .spread) {
      final list = _filledList(
        '_GrowableList',
        element,
        values,
        room: sure == 0 ? null : _number(sure),
      );
      _addElements(list, type, rest);
      return list;
    }
    final value = _expression(source.left(spread));
    final given = _spreadOf(spread, type, value);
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
    final slots = _filledSlots(element, values, room: room);
    return _newList(
      objects.own(name, [element]),
      [element],
      slots,
      _number(values.length),
    );
  }

  /// A storage with [values], which has [room] for more.
  _Typed _filledSlots(DartType element, List<_Typed> values, {_Typed? room}) {
    final kind = _slotsOf(element);
    final slots = values.isEmpty && room == null
        ? _createStorage(kind, 'empty', const [])
        : _createStorage(kind, null, [room ?? _number(values.length)]);
    for (final (i, value) in values.indexed) {
      _writeSlot(kind, slots.word, _literal(i), value);
    }
    return slots;
  }

  _Typed _createOwn(
    String name,
    List<DartType> types,
    List<_Typed> arguments,
  ) => _instantiate(
    _Routine(objects.ownClass(name).getConstructor('new')!, types),
    arguments,
  );

  _Typed _setOrMapLiteral(Node node) {
    final type = scope.resolve(source.type(node)) as InterfaceType;
    final types = type.typeArguments;
    final name = type.isDartCoreMap ? '_HashMap' : '_HashSet';
    final made = objects.ownClass(name).getConstructor('new')!;
    final keying = made.formalParameters;
    final result = _createOwn(name, types, keying.map(_default).toList());
    final elements = source.all(source.tree.rightPlace(node));
    // A table begins with room for four.
    final entries = elements.where(
      (e) => _isValue(e) || source.kind(e) == .mapEntry,
    );
    if (entries.length > 4) {
      _send(result, _message(.method, 'reserve'), [
        (name: null, value: _number(entries.length)),
      ], model.voidType);
    }
    _addElements(result, type, elements);
    return result;
  }

  void _addElements(_Typed to, InterfaceType type, Iterable<Node> elements) {
    for (final element in elements) {
      _addElement(to, type, element);
    }
  }

  /// Adds what [node] gives to the collection [to] of the class [type].
  void _addElement(_Typed to, InterfaceType type, Node node) {
    final tree = source.tree;
    final left = source.left(node), right = source.right(node);
    bool leaves(Node inner) =>
        !inner.isNone &&
        _normal(() {
              _addElement(to, type, inner);
              return true;
            }) ==
            null;

    switch (source.kind(node)) {
      case .nullAware:
        final given = _expression(left), absent = _isNull(given);
        final own = model.promoteToNonNull(_typeOf(left));
        void present() => _send(to, _message(.method, 'add'), [
          (name: null, value: _present(given, own)),
        ], model.voidType);
        _unless(absent, node, present);
      case .mapEntry:
        _addEntry(to, type, node);
      case .spread || .nullSpread:
        _addAll(to, type, node);
      case .branch:
        final parts = tree.rightPlace(node);
        _branch(
          node,
          left,
          () => leaves(tree.nodeAt(parts, 0)),
          () => leaves(tree.nodeAt(parts, 1)),
        );
      case .forIn when type.isDartCoreList && _isValue(right):
        // Every trip that comes to an end adds one element.
        _forEach(
          node,
          () => leaves(right),
          before: (given) {
            if (given.kind case final _Instances kind
                when _ownLists(kind).isNotEmpty) {
              _callOwn('_makeRoom', type.typeArguments, [to, given]);
            }
          },
        );
      case .forLoop || .forIn || .awaitForIn:
        _for(node, () => leaves(right));
      default:
        final [element] = type.typeArguments;
        _send(to, _message(.method, 'add'), [
          (name: null, value: _evaluated(node, element)),
        ], model.voidType);
    }
  }

  /// Runs [then], a part of [node], if [test] is zero or missing.
  void _unless(ValueId? test, Node node, void Function() then) {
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

  void _addEntry(_Typed to, InterfaceType type, Node node) {
    final [keyType, valueType] = type.typeArguments;
    // A null-aware part leaves out the whole entry, and what follows it is
    // not evaluated.
    void part(Node given, DartType type, void Function(_Typed) next) {
      if (source.kind(given) != .nullAware) {
        return next(_evaluated(given, type));
      }
      final operand = source.left(given);
      final value = _expression(operand), absent = _isNull(value);
      final own = model.promoteToNonNull(_typeOf(operand));
      void present() => next(_present(value, own));
      _unless(absent, node, present);
    }

    part(source.left(node), keyType, (key) {
      part(source.right(node), valueType, (value) => _put(to, key, value));
    });
  }

  void _put(_Typed map, _Typed key, _Typed value) => _send(
    map,
    _message(.method, '[]='),
    [(name: null, value: key), (name: null, value: value)],
    model.voidType,
  );

  /// [Spreads](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L10203-L10330)
  void _addAll(_Typed to, InterfaceType type, Node node) {
    final value = _expression(source.left(node));
    if (value.kind == _Value.nullValue) return;
    final absent = source.kind(node) == .nullSpread ? _isNull(value) : null;
    _unless(
      absent,
      node,
      () => _addSpread(to, type, node, _spreadOf(node, type, value)),
    );
  }

  DartType _spreadIn(Node node) =>
      model.promoteToNonNull(scope.resolve(_typeOf(source.left(node))));

  /// [value], which is not null, as what a collection of the class [type] can
  /// go through.
  _Typed _spreadOf(Node node, InterfaceType type, _Typed value) {
    final any = model.dynamicType;
    final iterated = type.isDartCoreMap
        ? model.mapType(any, any)
        : model.iterableDynamicType;
    final own = _spreadIn(node);
    return _checked(iterated, _present(value, own), own: own);
  }

  /// Adds what [given] has, which is not null.
  void _addSpread(_Typed to, InterfaceType type, Node node, _Typed given) {
    final own = _spreadIn(node);
    if (own is InterfaceType && _isSubtype(own, _spreadType(type))) {
      _send(to, _message(.method, 'addAll'), [
        (name: null, value: given),
      ], model.voidType);
      return;
    }
    if (type.isDartCoreMap) return _addPairs(to, type, node, given, own);
    final [element] = type.typeArguments;
    _eachOf(node, given, own, (value, from) {
      _send(to, _message(.method, 'add'), [
        (name: null, value: _checked(element, value, own: from)),
      ], model.voidType);
      return false;
    });
  }

  /// Adds each entry of the map [from], which has the type [own].
  void _addPairs(
    _Typed to,
    InterfaceType type,
    Node node,
    _Typed from,
    DartType own,
  ) {
    final map = own is InterfaceType
        ? own.asInstanceOf(model.mapElement)
        : null;
    final given = map?.typeArguments ?? [model.dynamicType, model.dynamicType];
    final entry = model.mapElement.library
        .getClass('MapEntry')!
        .instantiate(given);
    final entries = model.iterableType(entry);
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
        own: given[i],
      );
      _send(to, _message(.method, '[]='), [
        (name: null, value: part(0)),
        (name: null, value: part(1)),
      ], model.voidType);
      return false;
    });
  }

  /// What the method addAll of a collection of the class [type] takes.
  DartType _spreadType(InterfaceType type) =>
      type.isDartCoreMap ? type : model.iterableType(type.typeArguments.single);
}

/// [For-in](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L18470-L18560)
extension on _Builder {
  /// Each element is bound to a fresh variable, or goes to a variable that
  /// was there. [before] gets what the loop goes through.
  bool _forEach(
    Node node,
    bool Function() body, {
    void Function(_Typed source)? before,
  }) {
    final parts = source.tree.leftPlace(node);
    final target = source.tree.nodeAt(parts, 0);
    final values = source.tree.nodeAt(parts, 1);
    final retained = _bindings;
    bool each(_Typed value, DartType type) {
      _bindElement(target, value, type);
      return body();
    }

    final returns = source.kind(node) == .awaitForIn
        ? _eachEvent(node, values, each)
        : _each(node, values, each, before: before);
    if (!returns) _lastUses(retained);
    _retained?.length = retained;
    return returns;
  }

  /// Runs [body] for each element of [iterable], which has the type [as].
  bool _each(
    Node node,
    Node iterable,
    bool Function(_Typed value, DartType type) body, {
    DartType? as,
    void Function(_Typed source)? before,
  }) {
    final own = scope.resolve(_typeOf(iterable));
    final values = _checked(
      as ?? model.iterableDynamicType,
      _expression(iterable),
      own: own,
    );
    before?.call(values);
    return _eachOf(node, values, own, body);
  }

  /// Runs [body] for each element of [source], which has the type [own].
  bool _eachOf(
    Node node,
    _Typed source,
    DartType own,
    bool Function(_Typed value, DartType type) body,
  ) {
    final element = switch (own) {
      InterfaceType() =>
        own.asInstanceOf(model.iterableElement)?.typeArguments.single,
      _ => null,
    };
    if (source.kind case final _Instances kind
        when kind.types.isEmpty && _ownLists(kind).length == kind.length) {
      return _readList(node, source, element ?? model.dynamicType, body);
    }
    if (_mayBeList(own, source.kind)) {
      return _walk(node, source, element ?? model.dynamicType, body);
    }
    final getter = model.iterableElement.getGetter('iterator')!;
    final iterator = _send(
      source,
      _message(.getter, 'iterator'),
      const [],
      (getter.returnType as InterfaceType).element.instantiate([
        element ?? model.dynamicType,
      ]),
    );
    return _loop(
      node,
      () {
        final type = element ?? model.dynamicType;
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
          model.boolType,
        ).word,
      ),
    );
  }

  /// Whether a value of the type [own] can be one of the lists that share their
  /// reads and only the run tells, as [kind] admits others.
  bool _mayBeList(DartType own, _Kind kind) {
    if (own is! InterfaceType ||
        own.asInstanceOf(model.listElement) == null ||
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
    Node node,
    _Typed source,
    DartType element,
    bool Function(_Typed value, DartType type) body,
  ) {
    final length = _send(
      source,
      _message(.getter, 'length'),
      const [],
      model.intType,
    );
    final read = (
      access: _Access.method,
      name: '_at',
      library: objects.ownClass('_List').library,
      types: const <DartType>[],
      isOwn: false,
    );
    final index = model.freshVariable('index');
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
    Node node,
    _Typed source,
    DartType element,
    bool Function(_Typed value, DartType type) body,
  ) {
    final kind = _declared(element) ?? (throw const _OutsideSlice());
    final types = [element], walk = _callOwn('_startWalk', types, [source]);
    final walked = _fieldOf(walk, 0), length = _fieldOf(walk, 1);
    final index = model.freshVariable('index');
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
    final type = isExact(element) ? element : model.objectQuestionType;
    final list = objects.own('_GrowableList', [element]);
    final slots = _fieldNamed(list, '_slots'), kind = slots.kind as _Storage;
    final result = _Record(2, const [], [_Value.integer, kind.item]);
    final rest = objects.ownFunction('_restOf', [type]);
    final walked = rest.typeOf(rest.element.formalParameters.first);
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
            final given = f._staticCall(rest, [walked, length]);
            return step(f._fieldOf(given, 0).word, f._fieldOf(given, 1));
          },
        );
      },
    );
  }

  /// Whether all lists with the static type of elements [type] hold them the
  /// same way. A list of a subtype can hold numbers in its own way, and null
  /// in a record as if it were one.
  bool _isHeldAlike(DartType type) {
    // Whether every value of [t] is an object, which makes one of a record.
    bool isObject(DartType t) =>
        model.isNonNullable(t) &&
        (t is RecordType
            ? t.fields.any(isObject)
            : !isExact(t) && !admitsScalars(t));
    if (!isExact(type)) {
      return isObject(type) || type is! RecordType && !admitsScalars(type);
    }
    return model.isNonNullable(type) &&
        (type is RecordType
            ? type.fields.every(_isHeldAlike)
            : !type.isDartCoreNum);
  }

  void _bindElement(Node target, _Typed value, DartType type) {
    switch (source.kind(target)) {
      case .loopVariable:
        final v = source.variableAt(target);
        _initialize(v, _checked(v.type, value, own: type));
      case .declareFinal || .declareVar:
        _destructured(source.left(target), value);
      default:
        final place = _placeOf(target);
        place.write(_checked(place.type, value, own: type));
    }
  }
}
