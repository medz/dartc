part of '../dartc_translation.dart';

/// Function.apply.
bool _isApply(MethodElement e) =>
    e.name == 'apply' &&
    e.enclosingElement.name == 'Function' &&
    e.library.isDartCore;

/// Calls with arguments that the program counts and names while it runs.
extension on _Builder {
  _Typed _apply(MethodElement apply, List<Node> list) {
    final function = _expression(list.first);
    final [positional, named] = [
      for (final i in [1, 2])
        switch (list.elementAtOrNull(i)) {
          null => null,
          final node => source.bare(node),
        },
    ];
    if (_literalArguments(positional!, named) case final args?) {
      return _callValue(function, args);
    }
    final parameters = apply.formalParameters;
    _Typed argument(int i, Node? node) {
      final type = parameters[i].type;
      final value = node == null ? _null : _evaluated(node, type);
      return _as(value, _declared(type)!);
    }

    return _defer(
      Declaration(library: 'dartc:functions', name: 'apply'),
      [
        _toGeneral(_checked(parameters.first.type, function)),
        argument(1, positional),
        argument(2, named),
      ],
      _Value.managed,
      (f, words) => f._applyTo(words[0].word, words[1], words[2]),
    );
  }

  /// The arguments in two literals that show how many there are, or null.
  List<_Argument>? _literalArguments(Node positional, Node? named) {
    List<Node>? elements(Node? node, Kind kind) => switch (node) {
      null => const [],
      _ when source.kind(node) == .nullLiteral => const [],
      _ when source.kind(node) == kind => source.all(
        source.tree.rightPlace(node),
      ),
      _ when source.kind(node) == .constant => elements(
        source.left(node),
        kind,
      ),
      _ => null,
    };
    final values = elements(positional, .list);
    final entries = elements(named, .setOrMap);
    if (values == null || !values.every(_isPlain)) return null;
    bool plain(Node e) =>
        source.kind(e) == .mapEntry &&
        source.kind(source.left(e)) == .symbol &&
        source.kind(source.right(e)) != .nullAware;
    if (entries == null || !entries.every(plain)) return null;
    _Typed held(Node item, Node literal) => source.kind(literal) == .constant
        ? _constant(source.constant(item))
        : _evaluated(
            item,
            (source.type(literal) as InterfaceType).typeArguments.last,
          );
    final args = <_Argument>[
      for (final v in values) (name: null, value: held(v, positional)),
    ];
    final byName = <String, _Argument>{};
    for (final e in entries) {
      final name = source.text(source.tree.leftName(source.left(e)));
      byName[name] = (name: name, value: held(source.right(e), named!));
    }
    return [...args, ...byName.values];
  }

  /// Whether the [element] of a list is one value.
  bool _isPlain(Node element) => switch (source.kind(element)) {
    .spread || .nullSpread || .nullAware || .branch || .caseCondition => false,
    .forLoop || .forIn || .awaitForIn => false,
    _ => true,
  };

  /// Calls whatever [function] is with what [positional] and [named] hold.
  _Typed _applyTo(ValueId function, _Typed positional, _Typed named) {
    final targets = _targetsOf(_Functions(const [], type: model.functionClass));
    if (targets.isEmpty) _unreachable();
    final count = _lengthOf(positional), names = _lengthOf(named);
    return _selectByTag(
      [for (final t in targets) (t.tag, t)],
      () => _define(ClassTag(function)),
      (t, _, _) => _entering(t, function, () {
        final code = _dynamicTarget(_routineOf(t), const []);
        final args = _collected(
          code.element.formalParameters,
          (positional, count),
          (named, names),
        );
        final self = _boundIn(function, t);
        return _as(
          _enterFunction(
            code,
            self,
            args,
            dynamicCall: true,
            checks: true,
            isOpen: true,
          ),
          _Value.managed,
        );
      }),
    );
  }

  ValueId _lengthOf(_Typed collection) => _choose(
    _define(IsNull(collection.word)),
    () => _integer(_literal(0)),
    () => _send(
      collection.as((collection.kind as _Instances).nonNull),
      _message(.getter, 'length'),
      const [],
      model.intType,
    ),
  ).word;

  /// A value for each of [parameters] from a list and a map, each with its
  /// length. They have to hold what is required and nothing else.
  List<_Argument> _collected(
    List<FormalParameterElement> parameters,
    (_Typed, ValueId) positional,
    (_Typed, ValueId) named,
  ) {
    final (list, count) = positional;
    final (map, names) = named;
    _Typed ask(_Typed collection, String name, _Typed value, DartType type) =>
        _send(
          collection.as((collection.kind as _Instances).nonNull),
          _message(.method, name),
          [(name: null, value: value)],
          type,
        );
    final byPlace = [
      for (final p in parameters)
        if (!p.isNamed) p,
    ];
    final required = byPlace.where((p) => p.isRequired).length;
    void admit(ValueId wrong) =>
        _choose(wrong, () => _absentMember(), () => _null);
    admit(_define(IntLess(count, _literal(required))));
    admit(_define(IntLess(_literal(byPlace.length), count)));
    final keys = {
      for (final p in parameters)
        if (p.isNamed)
          p: _object(sources._symbolObject(p.name!), sources._symbolClass),
    };
    final found = {
      for (final MapEntry(key: p, value: key) in keys.entries)
        p: _choose(
          _define(IsNull(map.word)),
          () => _flag(false),
          () => ask(map, 'containsKey', key, model.boolType),
        ).word,
    };
    var known = _literal(0);
    for (final has in found.values) {
      known = _define(IntAdd(known, has));
    }
    admit(_define(_isZero(_define(WordEquals(known, names)))));
    _Typed given(
      FormalParameterElement p,
      ValueId has,
      _Typed Function() value,
    ) => _choose(
      has,
      () => _as(value(), _Value.managed),
      () => p.isRequired ? _absentMember() : _toGeneral(_default(p)),
    );
    final any = model.dynamicType;
    return [
      for (final (i, p) in byPlace.indexed)
        (
          name: null,
          value: given(
            p,
            _define(IntLess(_literal(i), count)),
            () => ask(list, '[]', _number(i), any),
          ),
        ),
      for (final MapEntry(key: p, value: key) in keys.entries)
        (
          name: p.name,
          value: given(p, found[p]!, () => ask(map, '[]', key, any)),
        ),
    ];
  }
}
