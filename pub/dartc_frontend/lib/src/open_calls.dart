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
      f._passed(args, words),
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
        final callees = dynamicCall
            ? f._targetsOf(kind)
            : f._callees(kind, args, types.length, checks: checks);
        final (:own, :general) = f._takers(callees, args);
        _Typed callGeneral() => f._callOpen(
          words.first,
          [
            for (final (:name, :value) in f._passed(args, words))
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
        final byTag = f._byTag(own, args, types, dynamicCall: dynamicCall);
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

  /// The [targets] of a call by tag. A program can have thousands of functions,
  /// of which few take what a [dynamicCall] gives. The call fails alike in all
  /// others, so the first of them stands for those.
  List<(int, _Target)> _byTag(
    List<_Target> targets,
    List<_Argument> args,
    List<DartType> types, {
    required bool dynamicCall,
  }) {
    _Target? unfit;
    return [
      for (final t in targets)
        (t.tag, dynamicCall && !_isFit(t, args, types) ? unfit ??= t : t),
    ];
  }

  /// Whether [target] takes as many of [args] and [types] as there are. That is
  /// asked before what they are.
  /// [Binding actuals](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L13332-L13371)
  bool _isFit(_Target target, List<_Argument> args, List<DartType> types) =>
      (types.isEmpty || types.length == target.routine.ownParameters.length) &&
      _takenKinds(target, args) != null;

  /// Whether a value of [kind] takes several words, though one general word
  /// can hold it.
  static bool _isSpread(_Kind kind) =>
      kind.lanes.length > 1 && _representable(kind);

  /// The functions of [kind] that a call with [args] and [count] type arguments
  /// can reach, as the static type of the function says how many of both they
  /// take. Each argument also fits if the call needs no [checks].
  /// [Function subtypes](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/resources/type-system/subtyping.md#L228-L250)
  List<_Target> _callees(
    _Functions kind,
    List<_Argument> args,
    int count, {
    required bool checks,
  }) {
    bool takes(_Target t) => switch (_takenKinds(t, args)) {
      final kinds? =>
        checks ||
            args.indexed.every((a) => _fits(a.$2.value.kind, kinds[a.$1])),
      null => false,
    };
    return [
      for (final t in _targetsOf(kind))
        if (t.routine.ownParameters.length == count && takes(t)) t,
    ];
  }

  /// Splits the [targets] of a call. If many take one of [args] that is spread
  /// as a general word, they are `general`: that word is made once and the
  /// choice among them serves other calls too.
  ({List<_Target> own, List<_Target> general}) _takers(
    List<_Target> targets,
    List<_Argument> args,
  ) {
    final spread = {
      for (final (i, a) in args.indexed)
        if (_isSpread(a.value.kind)) i,
    };
    final own = <_Target>[], general = <_Target>[];
    for (final t in targets) {
      final taken = spread.isEmpty ? null : _takenKinds(t, args);
      final isGeneral =
          taken != null && spread.any((i) => taken[i] == _Value.managed);
      (isGeneral ? general : own).add(t);
    }
    return general.length > _few
        ? (own: own, general: general)
        : (own: targets, general: const []);
  }

  /// How [target] takes each of [args], or null if it takes others. Only the
  /// type of a function of C tells its parameters.
  List<_Kind?>? _takenKinds(_Target target, List<_Argument> args) {
    final parameters = (target.type as FunctionType).formalParameters;
    final names = args.map((a) => a.name);
    if (_argumentSlots(target.element, names, parameters: parameters) == null) {
      return null;
    }
    return [
      for (final p in _parametersFor(args, parameters))
        sources._declared(p!.type.closure),
    ];
  }

  /// Whether a value held as [own] can be one that is held as [taken].
  bool _fits(_Kind own, _Kind? taken) => switch ((own, taken)) {
    (_Value.nullValue, _) => true,
    (final _Record own, final _Record taken) =>
      own.shape == taken.shape &&
          own.fields.indexed.every((f) => _fits(f.$2, taken.fields[f.$1])),
    _ => _sharesValues(own, taken),
  };

  /// The [args] as a function of the type [type] takes them, so that one
  /// function serves all calls with it. It says Never or nothing for what only
  /// the type [seen] by the call tells.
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
          value: _asKnown(switch (own[i]?.type) {
            null || NeverType() => known[i]!.type,
            final type => type,
          }, value),
        ),
    ];
  }
}
