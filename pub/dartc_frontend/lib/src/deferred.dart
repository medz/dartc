part of '../dartc_frontend.dart';

/// A function whose code depends on the classes that the program creates, so
/// it is built when they are known. It reads names as [scope] does. Its
/// [emit] gives the result, or null if it returned on each path.
final class _Deferred(
  final _Routine scope,
  final List<_Kind> kinds,
  final _Kind result,
  final _Typed? Function(_Builder builder, List<_Typed> arguments) emit,
) {
  /// What the code follows from, once it is built.
  List<_Answer>? answers;
  MirFunction? body;

  bool get isCurrent => answers?.every((a) => a.holds) ?? false;
}

/// The [answer] to a question about the program so far.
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

/// The elements of [_all], which grows, that fit a type, in the order of
/// their tags.
final class _Within<T>(
  final Set<T> _all,
  final bool Function(T, DartType) _fits,
  final int Function(T) _tagOf,
) {
  final _found = <DartType, ({int count, List<T> fitting})>{};

  List<T> of(DartType type) {
    final last = _found[type] ?? (count: 0, fitting: const []);
    if (last.count == _all.length) return last.fitting;
    final more = [
      for (final e in _all.skip(last.count))
        if (_fits(e, type)) e,
    ];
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
      _origins.values.any((origin) => origin.$1.library == events) ||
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

  /// Builds the deferred functions among [called] whose code is missing or
  /// out of date, and adds what they call. Tells whether there were any.
  bool _completeAll(Set<Declaration> called) {
    var isDone = true;
    for (final id in called.toList()) {
      final call = _deferred[id];
      if (call == null || call.isCurrent) continue;
      isDone = false;
      final body = call.body = _complete(id, call);
      if (body != null) called.addAll(body.callees);
    }
    return !isDone;
  }

  /// Calls through an unknown receiver still bind defaults and check
  /// covariance, like any other call.
  MirFunction? _complete(Declaration id, _Deferred call) {
    _asked = call.answers = [];
    final f = _Builder(call.scope, this);
    final arguments = f._begin(call.kinds, call.result);
    try {
      if (call.emit(f, arguments) case final result?) {
        f._exit(f._as(result, call.result));
      }
    } on _Abrupt {
      // The last path ended in a throw.
    } on _OutsideSlice {
      if (f.at case final at?) refusals[id] = at;
      return null;
    } finally {
      _asked = null;
    }
    signatures?[id] = f._blocks.first.parameters.length;
    return f._finish(id);
  }
}
