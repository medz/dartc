part of '../dartc_frontend.dart';

/// Calls of a function that is known by its type alone. One function for each
/// type and kind of arguments chooses among all that the program has.
extension on _Builder {
  /// Calls [function], which gives a value held as [result].
  _Typed _callOpen(
    _Typed function,
    List<_Argument> args,
    List<DartType> types,
    _Kind result, {
    required bool dynamicCall,
    required bool checks,
  }) {
    final kind = function.kind as _Functions;
    final how = dynamicCall ? ' dynamic' : (checks ? ' checked' : '');
    String name(List<DartType> types) =>
        '${_messageKey(_message(.method, 'call', types), args)}$how';
    _Typed among(
      _Builder f,
      List<_Target> targets,
      List<_Typed> words,
      List<DartType> types,
    ) => f._callTargets(
      targets,
      words.first.word,
      _passed(args, words),
      types,
      dynamicCall: dynamicCall,
      checks: checks,
      isOpen: true,
    );
    final values = [function, for (final a in args) a.value];
    return _deferFor(
      types,
      (types) => Declaration(
        library: 'dartc:functions',
        name: '${kind.key}.${name(types)} ${result.key}',
      ),
      values,
      result,
      (f, words, types) {
        final (:own, :general) = f._takers(kind, args, checks: checks);
        _Typed callGeneral() => f._callOpen(
          words.first,
          [
            for (final (:name, :value) in _passed(args, words))
              (
                name: name,
                value: _isSpread(value.kind) ? f._toGeneral(value) : value,
              ),
          ],
          types,
          result,
          dynamicCall: dynamicCall,
          checks: checks,
        );
        if (own.isEmpty && general.isNotEmpty) return callGeneral();
        final byTag = [for (final t in own) (t.tag, t)];
        _Typed callOwn() => _needsTable(byTag)
            ? f._callSelected(
                byTag,
                types,
                (types) =>
                    Declaration(library: 'dartc:functions', name: name(types)),
                words,
                result,
                (f, target, words, types) => among(f, [target], words, types),
              )
            : among(f, own, words, types);
        if (general.isEmpty) return callOwn();
        final isOwn = f._matchTags(
          {for (final t in own) t.tag, for (final t in general) t.tag},
          () => f._define(ClassTag(words.first.word)),
          {for (final t in own) t.tag},
        );
        return f._choose(isOwn.word, callOwn, callGeneral);
      },
    );
  }

  /// Whether a value of [kind] takes several words, though one general word
  /// can hold it.
  static bool _isSpread(_Kind kind) =>
      kind.lanes.length > 1 && _representable(kind);

  /// The functions of [kind] that a call with [args] can reach. If many take
  /// one that is spread as a general word, they are `general`: that word is
  /// made once and the choice among them serves other calls too.
  ({List<_Target> own, List<_Target> general}) _takers(
    _Functions kind,
    List<_Argument> args, {
    required bool checks,
  }) {
    final own = <_Target>[], general = <_Target>[];
    for (final t in _targetsOf(kind)) {
      final taken = _takenKinds(t, args);
      if (taken == null) {
        own.add(t);
        continue;
      }
      final pairs = [
        for (final (i, a) in args.indexed) (a.value.kind, taken[i]),
      ];
      if (!checks && !pairs.every((p) => _fits(p.$1, p.$2))) continue;
      final isGeneral = pairs.any(
        (p) => _isSpread(p.$1) && p.$2 == _Value.managed,
      );
      (isGeneral ? general : own).add(t);
    }
    return general.length > _few
        ? (own: own, general: general)
        : (
            own: [...own, ...general]..sort((a, b) => a.tag.compareTo(b.tag)),
            general: const [],
          );
  }

  /// How [target] takes each of [args], or null if its type does not tell.
  List<_Kind?>? _takenKinds(_Target target, List<_Argument> args) =>
      switch (target.type) {
        FunctionType(:final formalParameters)
            when _argumentSlots(target.element, args.map((a) => a.name)) !=
                null =>
          [
            for (final p in _parametersFor(args, formalParameters))
              sources._declared(sources._closureOf(p.type)),
          ],
        _ => null,
      };

  /// Whether a value held as [own] can be one that is held as [taken].
  bool _fits(_Kind own, _Kind? taken) => switch ((own, taken)) {
    (_Value.nullValue, _) => true,
    (final _Record own, final _Record taken) =>
      own.shape == taken.shape &&
          own.fields.indexed.every((f) => _fits(f.$2, taken.fields[f.$1])),
    _ => _sharesValues(own, taken),
  };

  /// The [args] as a function of the type [type] takes them, so that one
  /// function serves all calls with it. It says Never for what only the type
  /// [seen] by the call tells.
  List<_Argument> _asTaken(
    FunctionType type,
    DartType? seen,
    List<_Argument> args,
  ) {
    final own = _parametersFor(args, type.formalParameters);
    final known = seen is FunctionType
        ? _parametersFor(args, seen.formalParameters)
        : own;
    return [
      for (final (i, (:name, :value)) in args.indexed)
        (
          name: name,
          value: _asKnown(
            (own[i].type is NeverType ? known : own)[i].type,
            value,
          ),
        ),
    ];
  }
}
