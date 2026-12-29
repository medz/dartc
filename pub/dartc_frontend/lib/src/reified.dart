part of '../dartc_frontend.dart';

/// A function that is built again when what it relies on changes.
abstract class _Unit(final _Demand demand);

/// The run-time types that a function takes after its arguments. Only its
/// code tells which of the types that its [variables] stand for it needs, so
/// the users, which call it, are built again when it asks for another one.
final class _Demand(final List<TypeParameterElement> variables) {
  /// That of the functions that no type parameter is around.
  static final none = _Demand(const []);

  static _Demand of(List<TypeParameterElement> variables) =>
      variables.isEmpty ? none : _Demand(variables);

  final places = <int>[];
  final _users = <_Unit>{};

  /// Takes note that [unit] calls the function, if that can matter.
  void isUsedBy(_Unit unit) {
    if (variables.isNotEmpty) _users.add(unit);
  }
}

/// A class or a function object, whose code its instances share.
abstract class _Reified() {
  /// Its type arguments, where the parameters of its declaration stand for
  /// themselves if they have no code of their own.
  List<DartType> get arguments;
  List<TypeParameterElement> get parameters;

  /// What tells its instances from others at run time.
  int get tag;

  /// How many words the instances have for anything else, and which of these
  /// hold objects or borrow addresses.
  int get size;
  InstanceEdges get edges;
  int get borrowed;

  /// The one closed type that each argument has in all instances so far, or
  /// null for another one.
  List<DartType?>? _known;

  /// The arguments of its instances by both names, since that changed.
  List<DartType>? _heldNow, _enteredNow;

  /// The arguments that instances hold, by their places, since code asks.
  final _held = <int>[];

  /// The bodies that rely on what is known, and those that make instances or
  /// read what these hold.
  final _readers = <_Unit>{};
  final _users = <_Unit>{};

  late final isShared = arguments.any((t) => t.isOpen);
}

extension on LibraryMir {
  void _rebuild(Iterable<_Unit> bodies) {
    for (final body in bodies.toList()) {
      switch (body) {
        case final _Instance instance:
          _wait(instance);
        case final _Deferred call:
          call.answers = null;
      }
    }
  }

  /// The arguments of the instances of [r] as a test names them.
  List<DartType> _argumentsOf(_Reified r) {
    if (!r.isShared) return r.arguments;
    if (_building case final body?) r._readers.add(body);
    return r._heldNow ??= _argumentsAs(r, (p) => p.held);
  }

  /// The arguments of the instances of [r] as a call that enters one does.
  List<DartType> _enteredArguments(_Reified r) {
    if (!r.isShared) return r.arguments;
    if (_building case final body?) r._readers.add(body);
    return r._enteredNow ??= _argumentsAs(r, (p) => p.entered);
  }

  /// The arguments of the instances of [r]. One that is not known goes by the
  /// [name] of the parameter that an instance holds.
  List<DartType> _argumentsAs(
    _Reified r,
    TypeParameterElement Function(TypeParameterElement) name,
  ) => [
    for (final (i, t) in r.arguments.indexed)
      if (t.isOpen)
        switch (r._known?[i]) {
          final known? => known,
          null when t.isAny => name(r.parameters[i]).any.type,
          null => name(r.parameters[i]).type,
        }
      else
        t,
  ];

  /// What holds for the types of all instances of [c].
  InterfaceType _typeOf(_Class c) => withArguments(c.type, _argumentsOf(c));

  /// As [_typeOf], where nothing stands for an argument that is not known.
  InterfaceType _boundOf(_Class c) => withArguments(c.type, [
    for (final t in _argumentsOf(c)) t.isOpen ? model.someType : t,
  ]);

  /// The static types that hold every value of [kind] but null.
  Iterable<InterfaceType> _boundsOf(_Instances kind) =>
      kind.classes.map(_boundOf).followedBy(kind.types);

  /// Takes note of an instance of [r] with the arguments [types].
  void _note(_Reified r, List<DartType> types) {
    if (!r.isShared) return;
    _arguments.share(types);
    if (r is _Target && model.sharing.isAsked) {
      _meet(r.parameters, r.routine.shape, types);
    }
    final given = knownOf(types), known = r._known;
    if (known == null) {
      r._known = given;
      r._heldNow = r._enteredNow = null;
      return _rebuild(r._readers);
    }
    var isWider = false;
    for (final (i, t) in given.indexed) {
      if (known[i] != null && known[i] != t) {
        known[i] = null;
        isWider = true;
      }
    }
    if (!isWider) return;
    r._heldNow = r._enteredNow = null;
    _rebuild(r._readers);
  }

  /// Where instances of [r] hold the type for the parameter at [place].
  int _slotOf(_Reified r, int place) {
    r._users.add(_building!);
    if (!r._held.contains(place)) {
      r._held.add(place);
      _rebuild(r._users);
      _layOut(r);
    }
    return r.size + r._held.indexOf(place);
  }

  /// Tells the collector which words of an instance of [r] hold objects.
  void _layOut(_Reified r) {
    layouts[r.tag] = (
      strong: [
        ...r.edges.strong,
        for (final (i, _) in r._held.indexed) r.size + i,
      ],
      weak: r.edges.weak,
    );
    _borrowed[r.tag] = r.borrowed;
  }

  /// The type arguments that constant instances hold after their fields, once
  /// all are known.
  void _finishConstants() {
    // A type can be one more.
    for (var i = 0; i < _constantInstances.length; i++) {
      final (:symbol, :size, :owner, :types) = _constantInstances[i];
      _constants.data[symbol]!.fields
        ..length = size
        ..addAll([for (final place in owner._held) _typeObject(types[place])]);
    }
  }

  /// The constant instance of [r] with [fields].
  String _constantInstance(
    _Reified r,
    int tag,
    List<DartType> types,
    List<_Word> fields,
  ) {
    if (r is _Class) _heldBy(r, fields);
    if (!r.isShared) return _constants.add(tag, fields);
    _note(r, types);
    final count = _constants.data.length;
    final symbol = _constants.add(tag, [
      ...fields,
    ], types: types.map((t) => t.key).join(','));
    if (_constants.data.length > count) {
      _constantInstances.add((
        symbol: symbol,
        size: fields.length,
        owner: r,
        types: types,
      ));
    }
    return symbol;
  }
}

/// Run-time types as words.
extension on _Builder {
  /// The word for [type]. Those among [bound] are the type parameters of the
  /// function types around it.
  ValueId _typeWord(
    DartType type, [
    List<TypeParameterElement> bound = const [],
  ]) {
    if (!type.isOpenBeyond(bound)) {
      final word = sources._typeObject(type, bound);
      return _define(ConstantReference(word.reference!));
    }
    if (type case TypeParameterType(:final element)) {
      final word = _variableWord(element);
      return !type.isNullable
          ? word
          : _typeCall('_nullableType', [_typeOfWord(word)]);
    }
    final shaped = sources._shapedType(type, bound);
    final form = _object(shaped.form, objects.own('_TypeForm', const []));
    final arguments = [
      for (final t in shaped.arguments) _typeOfWord(_typeWord(t, shaped.bound)),
    ];
    return type.isDartAsyncFutureOr
        ? _typeCall('_madeFutureOr', [
            form,
            arguments.single,
            _flag(shaped.isNullable),
          ])
        : _madeType(form, arguments, isNullable: shaped.isNullable).word;
  }

  /// The type of [form], which is not that of FutureOr, with [arguments].
  _Typed _madeType(
    _Typed form,
    List<_Typed> arguments, {
    bool isNullable = false,
  }) => switch (arguments) {
    [final a] || [final a, _] => _callOwn('_madeOf', const [], [
      form,
      a,
      arguments.length == 1 ? _null : arguments[1],
      _flag(isNullable),
    ]),
    _ => _callOwn('_madeType', const [], [
      form,
      _filledSlots(sources._anyType, arguments),
      _flag(isNullable),
    ]),
  };

  _Typed _typeOfWord(ValueId word) => .of(sources._typeKind, word);

  /// Calls what the libraries have for types.
  ValueId _typeCall(String name, List<_Typed> arguments) =>
      _callOwn(name, const [], arguments).word;

  /// Whether the type of the word [a] is a subtype of [b]. Mostly it is the
  /// same, which needs no call.
  ValueId _isSubtypeWord(ValueId a, DartType b) {
    final wanted = _typeWord(b), known = _symbolOf(a);
    if (a == wanted || known != null && known == _symbolOf(wanted)) {
      return _literal(1);
    }
    sources._testsTypes = true;
    return _choose(
      _define(WordEquals(a, wanted)),
      () => _flag(true),
      () => _boolean(
        _typeCall('_isSubtype', [_typeOfWord(a), _typeOfWord(wanted)]),
      ),
    ).word;
  }

  /// The constant that [word] is the address of, if the block at hand says so.
  String? _symbolOf(ValueId word) {
    final op = operationOf(word);
    return op is ConstantReference ? op.symbol : null;
  }

  /// The type that [v] stands for.
  ValueId _variableWord(TypeParameterElement v) {
    v = v.some ?? v;
    if (_viewed[v] case final read?) return read();
    final place = _unit.demand.variables.indexOf(v), e = element;
    if (place < 0) throw const _OutsideSlice();
    if (_unit is _Instance) {
      if (e is LocalFunctionElement && place < _outerCount(e)) {
        return _heldType(
          _locals[e]!.word,
          closures.target(closures.local(e, routine)),
          place,
        );
      }
      final owner = e.enclosingElement;
      if (routine.hasReceiver &&
          owner is InterfaceElement &&
          owner is! ExtensionTypeElement &&
          place < owner.typeParameters.length) {
        return _argumentWord(_this!, owner, place);
      }
    }
    return _hiddenWord(place);
  }

  /// How many type parameters the functions around [e] have.
  int _outerCount(LocalFunctionElement e) =>
      _Routine._parametersOf(e).length - e.typeParameters.length;

  /// The word that the callers pass for the variable at [place].
  ValueId _hiddenWord(int place) {
    final places = _unit.demand.places;
    if (!places.contains(place)) {
      places.add(place);
      sources._rebuild(_unit.demand._users);
    }
    return _hidden[place] ??= value();
  }

  /// The words that the function [callee] takes for [types].
  List<_Typed> _hiddenFor(_Unit callee, List<DartType> types) {
    callee.demand.isUsedBy(_unit);
    sources._arguments.share(types);
    final words = <_Typed>[];
    // To name a type can lead to a new demand.
    while (words.length < callee.demand.places.length) {
      final place = callee.demand.places[words.length];
      words.add(_typeOfWord(_typeWord(types[place])));
    }
    return words;
  }

  ValueId _heldType(ValueId object, _Reified r, int place) =>
      _define(ReadField(object, sources._slotOf(r, place), reference: true));

  /// The words for [types] that a new instance of [r] has to hold.
  List<ValueId> _heldTypes(_Reified r, List<DartType> types) {
    if (!r.isShared) return const [];
    sources._note(r, types);
    r._users.add(_unit);
    final words = <ValueId>[];
    while (words.length < r._held.length) {
      words.add(_typeWord(types[r._held[words.length]]));
    }
    return words;
  }

  /// The argument at [place] of [object] as an instance of [owner].
  ValueId _argumentWord(_Typed object, InterfaceElement owner, int place) {
    final kind = object.kind;
    if (kind is! _Instances) throw const _OutsideSlice();
    if (kind.types.isEmpty && kind.classes.length <= _few) {
      return _argumentAmong(kind.classes, object.word, owner, place);
    }
    return _defer(
      Declaration(
        library: 'dartc:types',
        name: '${kind.key} as ${owner.library.uri} ${owner.name} $place',
      ),
      [object],
      sources._typeKind,
      (f, words) => f._typeOfWord(
        f._argumentAmong(f.objects.all(kind), words.single.word, owner, place),
      ),
    ).word;
  }

  ValueId _argumentAmong(
    List<_Class> classes,
    ValueId object,
    InterfaceElement owner,
    int place,
  ) {
    DartType argument(_Class c) =>
        sources._typeOf(c).asInstanceOf(owner)!.typeArguments[place];
    if (_typeInTable(object, {for (final c in classes) c: argument(c)})
        case final type?) {
      return type.word;
    }
    return _selectByTag(
      [
        for (final c in classes)
          if (argument(c) case final type)
            (c.tag, (type.isOpen ? c : null, type)),
      ],
      () => _define(ClassTag(object)),
      (answer, _, _) {
        final (c, type) = answer;
        return _typeOfWord(
          c == null
              ? _typeWord(type)
              : _viewing(c, object, () => _typeWord(type)),
        );
      },
    ).word;
  }

  /// Lets the types that [object], an instance of [r] itself, holds stand for
  /// the parameters of that while [run] names them.
  T _viewing<T>(_Reified r, ValueId object, T Function() run) => _naming([
    for (final (i, p) in r.parameters.take(r.arguments.length).indexed)
      (p.held, () => _heldType(object, r, i)),
  ], run);

  /// As [_viewing] while [run] calls into [object].
  _Typed _entering(_Reified r, ValueId object, _Typed Function() run) =>
      _enteringWith([
        for (final (i, p) in r.parameters.take(r.arguments.length).indexed)
          (p.entered, () => _heldType(object, r, i)),
      ], run);

  /// As [_entering] for the arguments that [object] has as an [owner].
  _Typed _enteringAs(
    InterfaceElement owner,
    _Typed object,
    _Typed Function() run,
  ) => _enteringWith([
    for (final (i, p) in owner.typeParameters.indexed)
      (p.entered, () => _argumentWord(object, owner, i)),
  ], run);

  /// What [run] gives, known by no type of the object that it enters. The
  /// next one can have others under the same names.
  _Typed _enteringWith(
    List<(TypeParameterElement, ValueId Function())> words,
    _Typed Function() run,
  ) => _naming(words, run).outside({
    for (final (p, _) in words) ...[p, p.any],
  });

  T _naming<T>(
    List<(TypeParameterElement, ValueId Function())> words,
    T Function() run,
  ) {
    final before = {for (final (p, _) in words) p: _viewed[p]};
    _viewed.addEntries([for (final (p, read) in words) MapEntry(p, read)]);
    try {
      return run();
    } finally {
      for (final MapEntry(:key, :value) in before.entries) {
        value == null ? _viewed.remove(key) : _viewed[key] = value;
      }
    }
  }
}

/// Function objects of one method that code of different kinds made. A mixin's
/// code for one type argument and its code for all of them each have a target,
/// and so a class tag, for the same method.
/// [Instance methods](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L15315-L15326)
extension on _Builder {
  /// The targets of either list that an object of the other one can equal.
  Set<_Target> _alike(List<_Target> a, List<_Target> b) {
    final methods = {for (final t in a) ?t.method}
        .intersection({for (final t in b) ?t.method});
    return {
      ...a.where(b.contains),
      ...a.followedBy(b).where((t) => methods.contains(t.method)),
    };
  }

  /// Whether [a] and [b], objects whose tags [tag] and [other] differ, are the
  /// same function. Both are then of one method with more than one target.
  _Typed _equalsAcross(
    Iterable<_Target> targets,
    ValueId a,
    ValueId b,
    ValueId tag,
    ValueId other,
  ) {
    _Typed same() => _boolean(_define(WordEquals(a, b)));
    final methods = <(ExecutableElement, _Kind?), List<_Target>>{};
    for (final t in targets) {
      if (t.method case final method?) (methods[method] ??= []).add(t);
    }
    return methods.values.where((of) => of.length > 1).fold(same, (rest, of) {
      // Selecting by tag takes them in the order of their tags.
      of.sort((a, b) => a.tag.compareTo(b.tag));
      final tags = [for (final t in of) t.tag];
      return () => _choose(
        _isAmong(tag, tags),
        () => _choose(
          _isAmong(other, tags),
          () => _boolean(_holdSameAcross(of, (a, tag), (b, other))),
          same,
        ),
        rest,
      );
    })();
  }

  /// Whether two objects of targets [of] one method bind the same receiver and
  /// give the same types to the method's own parameters.
  ValueId _holdSameAcross(
    List<_Target> of,
    (ValueId, ValueId) left,
    (ValueId, ValueId) right,
  ) {
    var all = _holdSameBound(of.first, left.$1, right.$1)!;
    for (final place in of.first.ownPlaces) {
      _Typed type((ValueId, ValueId) object) => _selectByTag(
        [for (final t in of) (t.tag, t)],
        () => object.$2,
        (t, _, _) => .of(
          sources._typeKind,
          t.told.contains(place)
              ? _heldType(object.$1, t, place)
              : _typeWord(t.arguments[place]),
        ),
      );
      all = _define(IntAnd(all, _equality(type(left), type(right))));
    }
    return all;
  }
}
