part of '../dartc_frontend.dart';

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
  ///
  /// Without names, that is one of a few calls that no static type checked, by
  /// the number of arguments. Code for each function would take the most of a
  /// program that has many.
  _Typed _applyTo(ValueId function, _Typed positional, _Typed named) {
    final any = _Functions(const [], type: model.functionClass);
    final targets = _targetsOf(any);
    if (targets.isEmpty) _unreachable();
    final count = _lengthOf(positional), names = _lengthOf(named);
    var least = 1 << 32, most = 0;
    for (final t in targets) {
      final byPlace = t.element.formalParameters.where((p) => !p.isNamed);
      least = min(least, byPlace.where((p) => p.isRequired).length);
      most = max(most, byPlace.length);
    }
    _Typed call(int length) => length > most
        ? _absentMember()
        : _choose(_define(WordEquals(count, _literal(length))), () {
            final args = <_Argument>[
              for (var i = 0; i < length; i++)
                (
                  name: null,
                  value: _askCollection(
                    positional,
                    '[]',
                    _number(i),
                    model.dynamicType,
                  ),
                ),
            ];
            return _choose(
              _define(_isZero(names)),
              () => _callFunction(
                .of(any, function),
                args,
                model.dynamicType,
                dynamicCall: true,
              ),
              () => _applyNamed(targets, function, args, named, names),
            );
          }, () => call(length + 1));
    return call(least);
  }

  /// Calls the [function], which is one of [targets], with [args] and some
  /// names.
  _Typed _applyNamed(
    List<_Target> targets,
    ValueId function,
    List<_Argument> args,
    _Typed named,
    ValueId names,
  ) {
    bool takes(_Target t) {
      final byName = [
        for (final p in t.element.formalParameters)
          if (p.isNamed) p.name,
      ];
      return byName.isNotEmpty &&
          _argumentSlots(t.element, [
                for (final a in args) a.name,
                ...byName,
              ]) !=
              null;
    }

    return _selectByTag(
      [for (final t in targets) (t.tag, takes(t) ? t : null)],
      () => _define(ClassTag(function)),
      (t, _, _) => t == null
          ? _absentMember()
          : _as(
              _callTargets(
                [t],
                function,
                [...args, ..._named(t.element.formalParameters, named, names)],
                const [],
                dynamicCall: true,
                checks: true,
                isOpen: true,
              ),
              _Value.managed,
            ),
    );
  }

  _Typed _askCollection(_Typed of, String name, _Typed value, DartType type) =>
      _send(of.as((of.kind as _Instances).nonNull), _message(.method, name), [
        (name: null, value: value),
      ], type);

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

  /// A value for each of [parameters] that has a name, from a [map] of the
  /// [length]. It has to hold what is required and nothing else.
  List<_Argument> _named(
    List<FormalParameterElement> parameters,
    _Typed map,
    ValueId length,
  ) {
    final found = <(FormalParameterElement, _Typed key, ValueId has)>[];
    var known = _literal(0);
    for (final p in parameters.where((p) => p.isNamed)) {
      final key = _object(sources._symbolObject(p.name!), sources._symbolClass);
      final has = _askCollection(map, 'containsKey', key, model.boolType).word;
      found.add((p, key, has));
      known = _define(IntAdd(known, has));
    }
    _choose(_define(WordEquals(known, length)), () => _null, _absentMember);
    return [
      for (final (p, key, has) in found)
        (
          name: p.name,
          value: _choose(
            has,
            () => _as(
              _askCollection(map, '[]', key, model.dynamicType),
              _Value.managed,
            ),
            () => p.isRequired ? _absentMember() : _toGeneral(_default(p)),
          ),
        ),
    ];
  }
}
