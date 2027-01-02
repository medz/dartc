part of '../dartc_frontend.dart';

/// Ends the build of a body that needs what the front end cannot give.
final class const _OutsideSlice() implements Exception;

/// A function whose code depends on the classes that the program creates, so
/// it is built when they are known. It reads names as [scope] does. Its
/// [emit] gives the result, or null if it returned on each path.
final class _Deferred(
  final Declaration id,
  final _Routine scope,
  super.demand,
  final List<_Kind> kinds,
  final _Kind result,
  final _Typed? Function(_Builder builder, List<_Typed> arguments) emit,
) extends _Unit {
  /// What the code follows from, once it is built.
  List<_Answer>? answers;
  BuiltFunction? body;

  bool get isCurrent => answers?.every((a) => a.holds) ?? false;
}

/// The answer to a question about the program so far.
final class _Answer(
  final List<Object?> Function() _ask,
  final List<Object?> _answer,

  /// What it follows from, and which type or shape of that.
  final _About about,
  final Object? of,
) {
  bool get holds {
    final now = _ask();
    return identical(now, _answer) ||
        now.length == _answer.length &&
            now.indexed.every((e) => e.$2 == _answer[e.$1]);
  }
}

/// Which of the elements so far fit a type, in the order of their tags.
///
/// Those that fit the same types are one [_Alike], which is looked at once for
/// each type.
abstract class _Within<T>(final int Function(T) _tagOf) {
  final _found = <DartType, _Fitting<T>>{};

  /// Those that alone can fit [type]. Only more come at the end.
  List<_Alike<T>> _candidates(DartType type);
  bool Function(DartType) _fits(DartType type);

  List<T> of(DartType type) {
    final all = _candidates(type);
    final found = _found[type] ??= _Fitting();
    if (found.seen < all.length) {
      final fits = _fits(type);
      found.alike.addAll(all.skip(found.seen).where((a) => fits(a.type)));
      found.seen = all.length;
    }
    final count = found.alike.fold(0, (n, a) => n + a.members.length);
    if (count == found.members.length) return found.members;
    return found.members = [for (final a in found.alike) ...a.members]
      ..sort((a, b) => _tagOf(a).compareTo(_tagOf(b)));
  }
}

final class _Alike<T>(
  /// The type that they have, or the shape of a class.
  final DartType type,
) {
  final members = <T>[];
}

/// The first [seen] of the candidates for a type have been looked at.
final class _Fitting<T>() {
  int seen = 0;
  final alike = <_Alike<T>>[];
  List<T> members = const [];
}

/// The created classes by each type that they implement.
final class _ClassesWithin._(
  final Map<InterfaceElement, List<_Alike<_Class>>> _under,
  final bool Function(InterfaceType shape, InterfaceType type) _isWithin,
) extends _Within<_Class> {
  new() : this._({}, hasShape);
  this : super((c) => c.tag);

  /// The same classes by the types whose code their objects run.
  late final own = _ClassesWithin._({}, hasOwnShape);

  void add(_Class c) {
    final one = _Alike<_Class>(c.shape)..members.add(c);
    for (final e in {
      c.element,
      for (final t in c.type.allSupertypes) t.element,
    }) {
      (_under[e] ??= []).add(one);
    }
    // An object of a class that only implements another never runs its code.
    for (final e in {for (final l in c.layers) l.type.element}) {
      (own._under[e] ??= []).add(one);
    }
  }

  @override
  List<_Alike<_Class>> _candidates(DartType type) =>
      _under[(type as InterfaceType).element] ?? const [];

  @override
  bool Function(DartType) _fits(DartType type) =>
      (shape) => _isWithin(shape as InterfaceType, type as InterfaceType);
}

/// The opened functions by their types.
final class _FunctionsWithin() extends _Within<_Target> {
  this : super((t) => t.tag);
  final _all = <_Alike<_Target>>[];
  final _byType = <DartType, _Alike<_Target>>{};

  void add(_Target t) {
    final type = t.type;
    (_byType[type] ??= () {
      final all = _Alike<_Target>(type);
      _all.add(all);
      return all;
    }()).members.add(t);
  }

  @override
  List<_Alike<_Target>> _candidates(DartType type) => _all;

  @override
  bool Function(DartType) _fits(DartType type) => instancesOf(type);
}

/// The deferred functions. Code reads what can still grow through [_ask], so
/// that only the functions that it changes are built again.
extension on LibraryMir {
  List<T> _ask<T>(
    List<T> Function() question, [
    _About about = .known,
    Object? of,
  ]) {
    final asked = _asked;
    final answer = question();
    _asked = asked?..add(_Answer(question, answer, about, of));
    return answer;
  }

  List<_Class> _coveredBy(bool Function(_Class)? admits) => _ask(
    () => [
      for (final c in _objects.all(_generalInstances))
        if (admits?.call(c) ?? true) c,
    ],
    .general,
  );

  List<Scalar> get _scalars => _ask(_generalScalars.toList);

  /// Whether some code uses the library of the event loop.
  bool get _schedules => _ask(() => [_usesEvents]).single;

  /// What is new asks only for what the last program had, as [_Partial] sees to.
  bool get _usesEvents {
    if (_known.isNotEmpty) return _known.contains('schedules');
    final events = _events;
    return _instances.values.any((i) => i.routine.library == events) ||
        variables.values.any((v) => v._variable.library == events);
  }

  LibraryElement? get _events => libraries.standard
      .where((library) => library.getTopLevelFunction(_eventLoop) != null)
      .firstOrNull;

  void _redirectPrint() {
    if (_redirectsPrint) return;
    _redirectsPrint = true;
    _printing.forEach(_wait);
  }

  bool get _receivesFromC => _ask(() => [receivesFromC]).single;

  bool get _servesHandles => _ask(() => [servesHandles]).single;

  bool get _startsIsolates => _ask(() => [startsIsolates]).single;

  bool get _recordsThrows => _ask(() => [readsTraces]).single;

  bool get _describesTypes => _ask(() => [_makesTypes]).single;

  /// What code can start to do without a change to all others.
  List<(String, bool)> get _flags => [
    ('namesGeneric', _namesGenericFunctions),
    ('namesFutureOr', _namesFutureOr),
    ('asksRecords', _asksRecords),
  ];

  bool _isSo(String flag) => _ask(
    () => [
      for (final (name, isSo) in _flags)
        if (name == flag) isSo,
    ],
    .flag,
    flag,
  ).single;

  /// The tags of all opened functions.
  List<int> get _openTags => _ask(
    () => {
      ..._closures.opened.keys,
      for (final MapEntry(key: tag, :value)
          in (_recall?.old.targets ?? const {}).entries)
        if (value.isOpened) tag,
    }.toList(),
    .functionTags,
  );

  bool get _hasGenericFunctions => _isSo('namesGeneric');

  bool get _hasFutureOr => _isSo('namesFutureOr');

  /// The functions among [reached] that calls have widened since, so
  /// that they are built again.
  List<Declaration> _widenedAmong(Set<Declaration> reached) {
    final widened = [
      for (final i in _waiting)
        if (reached.contains(i.id)) i.id,
    ];
    _waiting.clear();
    return widened;
  }

  /// Builds the deferred functions among [reached] again whose code is out of
  /// date, with what they reach then. Tells whether there were any.
  ///
  /// What a function reaches often makes objects that the same function covers,
  /// so each is built until it is up to date. Those behind it follow from more
  /// at once.
  bool _renew(Set<Declaration> reached, Set<ExecutableElement> exports) {
    var isDone = true;
    for (final id in reached.toList()) {
      final call = _deferred[id];
      if (call == null) continue;
      while (!call.isCurrent) {
        isDone = false;
        final body = call.body = _packed(_complete(call));
        _reach(
          [...?body?.callees, ..._widenedAmong(reached)],
          reached,
          exports,
        );
      }
    }
    return !isDone;
  }

  /// Calls through an unknown receiver still bind defaults and check
  /// covariance, like any other call.
  MirFunction? _complete(_Deferred call) {
    _asked = call.answers = [];
    _building = call;
    final f = _Builder(call.scope, this, call);
    final arguments = f._begin(call.kinds, call.result);
    try {
      if (call.emit(f, arguments) case final result?) {
        f._exit(f._as(result, call.result));
      }
    } on _Abrupt {
      // The last path ended in a throw.
    } on _OutsideSlice {
      if (f.site case final site?) _refusals[call.id] = site;
      return null;
    } finally {
      _asked = null;
      _building = null;
    }
    return f._finish(call.id);
  }
}
