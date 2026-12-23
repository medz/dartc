part of '../dartc_frontend.dart';

/// Function.apply.
bool _isApply(MethodElement e) =>
    e.name == 'apply' &&
    e.enclosingElement?.name == 'Function' &&
    e.library.isDartCore;

/// Calls with arguments that the program counts and names while it runs.
extension on _Builder {
  _Typed _apply(MethodInvocation node) {
    final list = node.argumentList.arguments;
    final function = _expression(list.first.argumentExpression);
    final [positional, named] = [
      for (final i in [1, 2])
        list.elementAtOrNull(i)?.argumentExpression.unParenthesized,
    ];
    if (_literalArguments(positional, named) case final args?) {
      return _callValue(function, args);
    }
    final parameters =
        (node.methodName.element as MethodElement).formalParameters;
    _Typed argument(int i, Expression? source) {
      final type = parameters[i].type;
      final value = source == null ? _null : _evaluated(source, type);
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
  List<_Argument>? _literalArguments(
    Expression? positional,
    Expression? named,
  ) {
    final values = switch (positional) {
      ListLiteral(:final elements) => elements,
      ast.NullLiteral() => const <CollectionElement>[],
      _ => null,
    };
    final entries = switch (named) {
      SetOrMapLiteral(isMap: true, :final elements) => elements,
      ast.NullLiteral() || null => const <CollectionElement>[],
      _ => null,
    };
    if (values == null || !values.every((v) => v is Expression)) return null;
    bool plain(CollectionElement e) =>
        e is MapLiteralEntry &&
        e.key is SymbolLiteral &&
        e.keyQuestion == null &&
        e.valueQuestion == null;
    if (entries == null || !entries.every(plain)) return null;
    _Typed held(Expression item, Expression literal) => _evaluated(
      item,
      (literal.staticType as InterfaceType).typeArguments.last,
    );
    final args = <_Argument>[
      for (final v in values)
        (name: null, value: held(v as Expression, positional!)),
    ];
    final byName = <String, _Argument>{};
    for (final e in entries.cast<MapLiteralEntry>()) {
      final name = _symbolText(e.key as SymbolLiteral);
      byName[name] = (name: name, value: held(e.value, named!));
    }
    return [...args, ...byName.values];
  }

  /// Calls whatever [function] is with what [positional] and [named] hold.
  _Typed _applyTo(ValueId function, _Typed positional, _Typed named) {
    final provider = library.typeProvider;
    final targets = _targetsOf(
      _Functions(const [], type: provider.functionType),
    );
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
      library.typeProvider.intType,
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
    final provider = library.typeProvider;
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
          () => ask(map, 'containsKey', key, provider.boolType),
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
    final any = provider.dynamicType;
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
