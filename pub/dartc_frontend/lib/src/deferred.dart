part of '../dartc_frontend.dart';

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
  MirFunction? body;

  bool get isMissing => answers == null && body == null;
  bool get isCurrent => answers?.every((a) => a.holds) ?? false;
}

/// The answer to a question about the program so far.
final class _Answer(
  final List<Object?> Function() _ask,
  final List<Object?> _answer,
) {
  bool get holds {
    final now = _ask();
    return identical(now, _answer) ||
        now.length == _answer.length &&
            now.indexed.every((e) => e.$2 == _answer[e.$1]);
  }
}

/// The elements of [_growing] that fit a type, in the order of their tags.
final class _Within<T>(
  final Set<T> _growing,
  final bool Function(T) Function(DartType) _fits,
  final int Function(T) _tagOf,
) {
  final _all = <T>[];
  final _found = <DartType, ({int count, List<T> fitting})>{};

  List<T> of(DartType type) {
    if (_all.length < _growing.length) {
      _all.addAll(_growing.skip(_all.length));
    }
    final last = _found[type] ?? (count: 0, fitting: const []);
    if (last.count == _all.length) return last.fitting;
    final more = _all.skip(last.count).where(_fits(type)).toList();
    final fitting = more.isEmpty
        ? last.fitting
        : ([...last.fitting, ...more]
            ..sort((a, b) => _tagOf(a).compareTo(_tagOf(b))));
    _found[type] = (count: _all.length, fitting: fitting);
    return fitting;
  }
}

/// The deferred functions. Code reads what can still grow through [_ask], so
/// that only the functions that it changes are built again.
extension on LibraryMir {
  List<T> _ask<T>(List<T> Function() question) {
    final asked = _asked;
    // What the question itself reads is part of its answer.
    _asked = null;
    final answer = question();
    _asked = asked?..add(_Answer(question, answer));
    return answer;
  }

  List<Scalar> get _scalars => _ask(_generalScalars.toList);

  /// The shapes of the general records.
  List<({_Record kind, int tag})> get _shapes => _ask(_records.values.toList);

  /// Whether some code uses the library of the event loop.
  bool get _schedules => _ask(() {
    final events = _declarations.standard
        .where((library) => library.getTopLevelFunction(_eventLoop) != null)
        .firstOrNull;
    return [
      _instances.values.any((i) => i.routine.library == events) ||
          variables.values.any((v) => v._variable.library == events),
    ];
  }).single;

  bool get _receivesFromC => _ask(() => [receivesFromC]).single;

  bool get _servesHandles => _ask(() => [servesHandles]).single;

  bool get _startsIsolates => _ask(() => [startsIsolates]).single;

  bool get _recordsThrows => _ask(() => [readsTraces]).single;

  /// Whether the files of [library] are read.
  bool _isRead(LibraryElement library) =>
      _ask(() => [_declarations.complete(library)]).single;

  /// Builds the deferred functions among [reached] that have no code, or else
  /// those whose code is out of date. What the first ones ask for can change
  /// the answers to the others once more. Tells whether there were any.
  bool _completeAll(Set<Declaration> reached) {
    final calls = [for (final id in reached) ?_deferred[id]];
    final missing = calls.where((c) => c.isMissing).toList();
    var isDone = true;
    for (final call
        in missing.isEmpty ? calls.where((c) => !c.isCurrent) : missing) {
      isDone = false;
      call.body = _complete(call);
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
      if (f.at case final at?) refusals[call.id] = at;
      return null;
    } finally {
      _asked = null;
      _building = null;
    }
    return f._finish(call.id);
  }
}
