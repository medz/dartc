part of '../dartc_frontend.dart';

/// Keeps the number of functions and classes that differ in nothing but their
/// type arguments within [Sharing.limit].
extension on LibraryMir {
  /// Takes note of [routine], for which there is no function yet.
  void _count(_Routine routine) {
    // The body of a constructor has the types of that.
    if (routine.shape.isEmpty || routine.isBody) return;
    final e = routine.element, all = _copies[e] ??= {};
    if (!all.add(routine) || all.length <= Sharing.limit) return;
    final hasOwn = _hasOwnTypes(e), isEndless = all.length > Sharing.named;
    if (!(hasOwn && isEndless) &&
        !_areTooMany(_shapesAmong(all, routine), hasOwn: hasOwn)) {
      return;
    }
    if (!hasOwn) return _refuseMore(e.enclosingElement!);
    // The others that already have many are likely to follow from the same.
    model.sharing.share([
      e,
      for (final MapEntry(key: other, value: all) in _copies.entries)
        if (all.length > Sharing.limit / 2 && _hasOwnTypes(other)) other,
    ]);
  }

  /// The shapes of those in [all] which are the same function as [routine] but
  /// for the types.
  Iterable<List<DartType>> _shapesAmong(Set<_Routine> all, _Routine routine) =>
      all
          .where((r) => r.nth == routine.nth && r.place == routine.place)
          .map((r) => r.shape);

  /// Whether some function that [e] is or is in has type parameters that do not
  /// belong to a class.
  bool _hasOwnTypes(ExecutableElement e) =>
      _Routine._parametersOf(e).any((p) => p.owner is! InterfaceElement) &&
      model.sharing.canShare(e) &&
      !model.sharing.shares(e);

  /// Takes note of the shape [type] of a class that no object has had yet.
  void _countClass(InterfaceType type) {
    final all = _classShapes[type.element] ??= [];
    all.add(type.typeArguments);
    if (all.length > Sharing.limit && _areTooMany(all, hasOwn: false)) {
      _refuseMore(type.element);
    }
  }

  void _refuseMore(Element owner) {
    final (file, offset) = model.placeOf(owner);
    throw Refusal(
      'a class with more than ${Sharing.limit} combinations of numbers as its '
      'type arguments',
      positionAt(file, offset),
    );
  }

  /// Whether there are too many of these [shapes]. A type that tells the layout
  /// of memory or is an argument of a mixin is only there because a source names
  /// it, so one alone makes no combinations.
  ///
  /// If records with code of their own are among them, these have to share it.
  /// With many [shapes] beside them the same function would soon have too many
  /// again. One that [hasOwn] types can share its code at once.
  bool _areTooMany(Iterable<List<DartType>> shapes, {required bool hasOwn}) {
    final all = <String>{};
    var hasRecords = false;
    for (final shape in shapes) {
      final own = <int>[], named = <int>[];
      for (final t in shape) {
        final hasCode = isExact(t);
        final isRecord = hasCode && t is RecordType;
        if (isRecord) hasRecords = true;
        (hasCode || t.isSome || t.isAny ? own : named).add(
          (isRecord ? model.someType : t).id.index,
        );
      }
      if (named.length > 1) own.addAll(named);
      all.add(own.join(','));
    }
    if (!hasRecords) return all.length > Sharing.limit;
    if (!hasOwn || all.length <= Sharing.limit / 2) {
      model.sharing.shareRecords();
    }
    model.sharing.keepsRecords = false;
    return true;
  }

  /// Takes note that [types] stand for [parameters], as far as code of this
  /// [shape], which all types share, has to tell those apart that have code of
  /// their own.
  void _meet(
    List<TypeParameterElement> parameters,
    List<DartType> shape,
    List<DartType> types,
  ) {
    for (var i = 0; i < types.length; i++) {
      if (!shape[i].isAny) continue;
      final reached = _reachedBy(parameters[i]), count = reached.types.length;
      reached.types.addAll(_reachedAs(types[i]));
      if (reached.types.length != count) _rebuild(reached.readers);
    }
  }

  _Reached _reachedBy(TypeParameterElement v) =>
      _reached[v.some?.source ?? v] ??= _Reached();

  /// What [type] can be: types with code of their own, and [Model.someType] for
  /// all others.
  List<DartType> _reachedAs(DartType type) {
    if (type is! TypeParameterType || !type.isAny) {
      return [isExact(type) ? type : model.someType];
    }
    final reached = _reachedBy(type.element);
    if (_building case final reader?) reached.readers.add(reader);
    return [
      for (final t in reached.types)
        type.isNullable && !t.isSome ? t.orNull : t,
    ];
  }
}

/// The types that a type parameter stands for in some call.
final class _Reached() {
  final types = <DartType>{};

  /// What is built again when there are more.
  final readers = <_Unit>{};
}

/// Objects have the same class wherever they are made. So code that all types
/// share makes those of a generic class by the type that it was called with.
extension on _Builder {
  /// The first of [types], the arguments of a class, which only running code
  /// knows.
  TypeParameterElement? _unknownAmong(List<DartType> types) {
    for (final type in types) {
      if (type case TypeParameterType(isAny: true, :final element)) {
        return element;
      }
    }
    return null;
  }

  /// What [each] gives for [types] with each type for [v] that has code of its
  /// own, or with one that has none. It has the type [result]. Without [v] the
  /// types are known.
  _Typed _perType(
    TypeParameterElement? v,
    List<DartType> types,
    DartType result,
    _Typed Function(List<DartType> types) each,
  ) {
    if (v == null) return each(types);
    final reached = sources._reachedAs(v.type), some = model.someType;
    final own = [
      for (final t in reached)
        if (!t.isSome) t,
      if (reached.isEmpty || reached.contains(some)) v.some!.type,
    ];
    final held = _declared(result)!, word = _typeWord(v.type);
    _Typed from(int at) {
      final type = own[at];
      _Typed run() => _as(
        each([
          for (final t in types) substitute(t, [v], [type]),
        ]),
        held,
      );
      return at == own.length - 1
          ? run()
          : _choose(
              _define(WordEquals(word, _typeWord(type))),
              run,
              () => from(at + 1),
            );
    }

    return from(0);
  }

  /// How this holds an object of the libraries' class [name] whose argument is
  /// [type].
  _Kind _kindOfOwn(String name, DartType type) => type.isAny
      ? _declared(objects.ownType(name, [type]))!
      : objects.own(name, [type]).kind;

  /// The class [name] of the libraries with the argument [type], or one whose
  /// fields are in the same places and do not depend on it.
  _Class _classLike(String name, DartType type) => objects.own(name, [
    if (type case TypeParameterType(isAny: true, :final element))
      element.some!.type
    else
      type,
  ]);

  /// What [use] gives, which has the type [result], for the class [name] of the
  /// libraries with the argument [type].
  _Typed _withOwn(
    String name,
    DartType type,
    DartType result,
    _Typed Function(_Class cls) use,
  ) => _perType(
    _unknownAmong([type]),
    [type],
    result,
    (types) => use(objects.own(name, types)),
  );

  /// [args] as the parameters of [target] take them. A receiver comes first.
  List<_Typed> _argumentsFor(_Routine target, List<_Typed> args) {
    final parameters = target.element.formalParameters;
    final first = args.length - parameters.length;
    return [
      for (var i = 0; i < args.length; i++)
        i < first
            ? args[i]
            : _refined(args[i], target.typeOf(parameters[i - first])),
    ];
  }
}
