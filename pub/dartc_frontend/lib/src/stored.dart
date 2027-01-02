part of '../dartc_frontend.dart';

/// What the last program was, by names and numbers that last.
final class _Stored(
  final Map<String, List<Tree>> trees,
  final Set<String> world,

  /// The members that no object can be the receiver of.
  final Set<Declaration> idle,

  /// The classes of the objects, by what [_TypeWriter] says of each.
  final List<List<String>> classes,

  /// How to ask for the instances of generic functions.
  final Map<Declaration, _Recipe> recipes,

  /// By the library and the name of the class of each type, or nothing.
  final Map<String, List<_Question>> questions,
  final _General general,

  /// The function objects by their tags, the boxes, and the functions that show.
  final Map<int, _StoredTarget> targets,
  final List<_StoredBox> boxes,
  final List<List<String>> shows,
  final List<_StoredMade> made,
  final Map<int, int> shapes,

  /// What stands for the type parameters whose code all types share.
  final Map<String, _StoredReached> reached,

  /// What the classes of the objects and those above them are like.
  final Map<String, Int64List> looks,
  final Map<String, int> layouts,
) {
  late final ProgramFacts facts;
}

/// What can be a general word: instances by the types of their classes and by
/// those that they have, numbers, and whether types show as they are.
typedef _General = ({
  List<List<String>> classes,
  List<List<String>> types,
  Set<Scalar> scalars,
  Set<bool> shown,
});

extension on LibraryMir {
  /// What this program had, of which [old] has the part that is not new. The
  /// deferred functions are among [reached]. What classes are like in the
  /// libraries that were [touched] since are others.
  _Stored _store(
    Set<Declaration> reached, [
    _Stored? old,
    Set<String> touched = const {},
  ]) {
    final before = old?.targets ?? const <int, _StoredTarget>{};
    final targets = _targetsStored(before);
    // A function that is gone can come back.
    bool isGone(int tag) => !targets.containsKey(tag);
    final gone = {for (final tag in before.keys.where(isGone)) 'opened $tag'};
    return _Stored(
      _trees,
      {...?old?.world.difference(gone), ..._worldOf()},
      old?.idle ??
          {
            for (final i in _instances.values)
              if (i.waits) i.id,
          },
      [
        ...?old?.classes,
        for (final c in _objects.created)
          (_TypeWriter(model)..add(c.shape)).words,
      ],
      {...?old?.recipes, ..._recipes()},
      old == null ? _questions(reached) : _joinedQuestions(old),
      _generalOf(),
      targets,
      _boxesStored(),
      _showsStored(),
      _madeStored(),
      _shapes,
      _reachedStored(old?.reached ?? const {}),
      _looks(old?.looks ?? const {}, touched),
      _layouts,
    );
  }

  /// All that functions which are only made at the end follow from, as names.
  Set<String> _worldOf() => {
    for (final c in _objects.created) ...[
      'class ${c.tag}',
      if (_known.isEmpty) 'told ${c.tag}',
    ],
    for (final t in _closures.targets) 'function ${t.tag}',
    for (final tag in _closures.opened.keys) 'opened $tag',
    for (final k in _closures.shows) 'shown ${k.key}',
    for (final k in _generalKinds) 'general ${k.key}',
    for (final s in _generalScalars) 'scalar $s',
    for (final k in _runtimeTypes.keys) 'type $k',
    for (final (symbol: _, sort: _, key: _, :type) in _forms)
      if (type is InterfaceType) _describedAs(type.element),
    for (final k in _boxes.keys) 'box $k',
    for (final e in entries.keys) 'entry $e',
    for (final id in _constants.made.values) 'made ${id.name}',
    for (final s in _typesShown) 'typesShown $s',
    for (final (name, isSo) in [
      ('readsTraces', readsTraces),
      ('servesHandles', servesHandles),
      ('receivesFromC', receivesFromC),
      ('startsIsolates', startsIsolates),
      ('endsIsolates', endsIsolates),
      ('readsNames', _readsNames),
      ('testsTypes', _testsTypes),
      ('makesTypes', _makesTypes),
      ..._flags,
      ('redirectsPrint', _redirectsPrint),
      ('general', _general != null),
      ('imports', _imports.isNotEmpty),
      ('schedules', _usesEvents),
      ('interrupts', _usesInterrupts),
    ])
      if (isSo) name,
  };

  /// What tells that the supertypes of [e] are described.
  String _describedAs(InterfaceElement e) =>
      'form ${e.library.uri} ${e.versionedName}';

  /// Takes what was so in the last program for what is.
  void _know(_Stored old) {
    _known = old.world;
    bool has(String name) => _known.contains(name);
    readsTraces |= has('readsTraces');
    servesHandles |= has('servesHandles');
    receivesFromC |= has('receivesFromC');
    startsIsolates |= has('startsIsolates');
    endsIsolates |= has('endsIsolates');
    _readsNames |= has('readsNames');
    _testsTypes |= has('testsTypes');
    _makesTypes |= has('makesTypes');
    _namesGenericFunctions |= has('namesGeneric');
    _namesFutureOr |= has('namesFutureOr');
    _asksRecords |= has('asksRecords');
    _redirectsPrint |= has('redirectsPrint');
    _constants.old = old.made;
    _oldShapes = old.shapes;
    _generalScalars.addAll(old.general.scalars);
    _typesShown.addAll(old.general.shown);
  }

  _General _generalOf() {
    List<String> words(DartType type) => (_TypeWriter(model)..add(type)).words;
    return (
      classes: [
        ...?_unread?.general.classes,
        for (final c in _generalInstances.classes) words(c.shape),
      ],
      types: [
        ...?_unread?.general.types,
        for (final t in _generalInstances.types) words(t),
      ],
      scalars: {..._generalScalars},
      shown: {..._typesShown},
    );
  }

  Map<Declaration, _Recipe> _recipes() => {
    for (final _Instance(:id, :routine) in _instances.values)
      if (routine.types.isNotEmpty &&
          !id.library.startsWith('dart') &&
          routine.element is! LocalFunctionElement &&
          routine.inherited == null &&
          routine.alias == null)
        id: ?_Recipe.of(routine),
  };

  /// The facts [a] of the last program and those of what is new, [b]. All of
  /// the libraries [touched] is new.
  ProgramFacts _joined(
    ProgramFacts a,
    ProgramFacts b,
    Map<Declaration, BuiltFunction> bodies,
    Set<String> touched,
  ) => ProgramFacts(
    start: a.start,
    eventLoop: a.eventLoop,
    libraryCleanup: a.libraryCleanup,
    entries: a.entries,
    heapless: {
      for (final MapEntry(:key, :value) in a.heapless.entries)
        if (!touched.contains(key.library)) key: value,
      ...b.heapless,
    },
    places: {...a.places, ...b.places},
    // Only the whole program tells all objects that a type has.
    constants: {
      ...b.constants,
      ...a.constants,
      for (final f in _forms) f.symbol: ?b.constants[f.symbol],
    },
    failures: {...a.failures, ...b.failures},
    layouts: {...a.layouts, ...b.layouts},
    generalTags: a.generalTags,
    labels: switch ((a.labels, b.labels)) {
      (final a?, final b?) => (base: a.base, names: {...a.names, ...b.names}),
      _ => a.labels,
    },
    features: a.features,
    scalarFunctions: {...a.scalarFunctions, ...b.scalarFunctions},
    readsTraces: a.readsTraces,
    tracesErrors: a.tracesErrors,
    startsIsolates: a.startsIsolates,
    servesHandles: a.servesHandles,
    initial: {...a.initial, ...b.initial},
    lazy: {...a.lazy, ...b.lazy},
    refusals: {
      for (final MapEntry(:key, :value) in <MapEntry<Declaration, Refusal>>[
        ...b.refusals.entries,
        ...a.refusals.entries,
      ])
        if (!bodies.containsKey(key)) key: value,
    },
  );

  /// A text that is the same for the same [value] in each program.
  String _keyOfConstant(Constant value) {
    String all(Iterable<Constant> values) =>
        values.map(_keyOfConstant).join(',');
    if (value.text case final text?) return '"$text"${text.length}';
    if (value.integer ?? value.boolean case final known?) return '$known';
    if (value.floating case final n?) return '${_doubleBits(n)}d';
    if (value.isNull) return 'null';
    if (value.symbol case final name?) return '#$name ${value.privacy?.uri}';
    if (value.about case final type?) return 'type ${type.key}';
    final own = '${value.type.key}:';
    if (value.elements ?? value.members case final items?) {
      return '$own[${all(items)}]';
    }
    if (value.entries case final map?) {
      return '$own{${all(map.keys)}:${all(map.values)}}';
    }
    if (value.fields case final fields?) {
      return '$own(${all(fields.positional)};${fields.named.keys}'
          '${all(fields.named.values)})';
    }
    if (_constantFunction(value) case final f?) {
      return '$own${f.declaration}${f.types.map((t) => t.key)}';
    }
    return '$own${value.enumIndex}<${all(_constantParts(value).values)}>';
  }
}
