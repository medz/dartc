part of 'async.dart';

/// Thrown when some of several futures have errors.
class ParallelWaitError<V, E>(
  /// The values of the futures without an error, and null for the others.
  final V values,

  /// The errors of the futures that have one, and null for the others.
  final E errors, {
  final int? _errorCount,
  final AsyncError? _defaultError,
}) extends Error {
  @override
  String toString() {
    final error = _defaultError;
    final count = _errorCount ?? 1;
    return [
      'ParallelWaitError',
      if (count > 1) '($count errors)',
      if (error != null) ': ${error.error}',
    ].join();
  }

  @override
  StackTrace? get stackTrace => _defaultError?.stackTrace ?? super.stackTrace;
}

/// What became of one future of several.
final class _Outcome<T>(final Future<T> _future) {
  T? value;
  AsyncError? error;
}

/// Completes with what [values] gives once every future is done, or with an
/// error that holds what [partial] and [errors] give.
Future<V> _allOf<V, P, E>(
  List<_Outcome<Object?>> outcomes,
  V Function() values,
  P Function() partial,
  E Function() errors,
) {
  final result = _Future<V>();
  var left = outcomes.length;
  void onDone() {
    if (--left > 0) return;
    final failed = [for (final outcome in outcomes) ?outcome.error];
    failed.isEmpty
        ? result._finish(values())
        : result._failLater(
            AsyncError(
              ParallelWaitError(
                partial(),
                errors(),
                errorCount: failed.length,
                defaultError: failed.first,
              ),
              failed.first.stackTrace,
            ),
          );
  }

  for (final outcome in outcomes) {
    _watchFor(
      result,
      outcome._future,
      (value) {
        outcome.value = value;
        onDone();
      },
      (error) {
        outcome.error = error;
        onDone();
      },
    );
  }
  return result;
}

extension FutureIterable<T> on Iterable<Future<T>> {
  Future<List<T>> get wait {
    final outcomes = [for (final future in this) _Outcome(future)];
    if (outcomes.isEmpty) return _Future.valued([]);
    return _allOf(
      outcomes,
      () => [for (final outcome in outcomes) outcome.value as T],
      () => [for (final outcome in outcomes) outcome.value],
      () => [for (final outcome in outcomes) outcome.error],
    );
  }
}

extension FutureRecord2<T1, T2> on (Future<T1>, Future<T2>) {
  Future<(T1, T2)> get wait {
    final a = _Outcome($1);
    final b = _Outcome($2);
    return _allOf(
      [a, b],
      () => (a.value as T1, b.value as T2),
      () => (a.value, b.value),
      () => (a.error, b.error),
    );
  }
}

extension FutureRecord3<T1, T2, T3> on (Future<T1>, Future<T2>, Future<T3>) {
  Future<(T1, T2, T3)> get wait {
    final a = _Outcome($1);
    final b = _Outcome($2);
    final c = _Outcome($3);
    return _allOf(
      [a, b, c],
      () => (a.value as T1, b.value as T2, c.value as T3),
      () => (a.value, b.value, c.value),
      () => (a.error, b.error, c.error),
    );
  }
}

extension FutureRecord4<T1, T2, T3, T4>
    on (Future<T1>, Future<T2>, Future<T3>, Future<T4>) {
  Future<(T1, T2, T3, T4)> get wait {
    final a = _Outcome($1);
    final b = _Outcome($2);
    final c = _Outcome($3);
    final d = _Outcome($4);
    return _allOf(
      [a, b, c, d],
      () => (a.value as T1, b.value as T2, c.value as T3, d.value as T4),
      () => (a.value, b.value, c.value, d.value),
      () => (a.error, b.error, c.error, d.error),
    );
  }
}

extension FutureRecord5<T1, T2, T3, T4, T5>
    on (Future<T1>, Future<T2>, Future<T3>, Future<T4>, Future<T5>) {
  Future<(T1, T2, T3, T4, T5)> get wait {
    final a = _Outcome($1);
    final b = _Outcome($2);
    final c = _Outcome($3);
    final d = _Outcome($4);
    final e = _Outcome($5);
    return _allOf(
      [a, b, c, d, e],
      () => (
        a.value as T1,
        b.value as T2,
        c.value as T3,
        d.value as T4,
        e.value as T5,
      ),
      () => (a.value, b.value, c.value, d.value, e.value),
      () => (a.error, b.error, c.error, d.error, e.error),
    );
  }
}

extension FutureRecord6<T1, T2, T3, T4, T5, T6>
    on
        (
          Future<T1>,
          Future<T2>,
          Future<T3>,
          Future<T4>,
          Future<T5>,
          Future<T6>,
        ) {
  Future<(T1, T2, T3, T4, T5, T6)> get wait {
    final a = _Outcome($1);
    final b = _Outcome($2);
    final c = _Outcome($3);
    final d = _Outcome($4);
    final e = _Outcome($5);
    final f = _Outcome($6);
    return _allOf(
      [a, b, c, d, e, f],
      () => (
        a.value as T1,
        b.value as T2,
        c.value as T3,
        d.value as T4,
        e.value as T5,
        f.value as T6,
      ),
      () => (a.value, b.value, c.value, d.value, e.value, f.value),
      () => (a.error, b.error, c.error, d.error, e.error, f.error),
    );
  }
}

extension FutureRecord7<T1, T2, T3, T4, T5, T6, T7>
    on
        (
          Future<T1>,
          Future<T2>,
          Future<T3>,
          Future<T4>,
          Future<T5>,
          Future<T6>,
          Future<T7>,
        ) {
  Future<(T1, T2, T3, T4, T5, T6, T7)> get wait {
    final a = _Outcome($1);
    final b = _Outcome($2);
    final c = _Outcome($3);
    final d = _Outcome($4);
    final e = _Outcome($5);
    final f = _Outcome($6);
    final g = _Outcome($7);
    return _allOf(
      [a, b, c, d, e, f, g],
      () => (
        a.value as T1,
        b.value as T2,
        c.value as T3,
        d.value as T4,
        e.value as T5,
        f.value as T6,
        g.value as T7,
      ),
      () => (a.value, b.value, c.value, d.value, e.value, f.value, g.value),
      () => (a.error, b.error, c.error, d.error, e.error, f.error, g.error),
    );
  }
}

extension FutureRecord8<T1, T2, T3, T4, T5, T6, T7, T8>
    on
        (
          Future<T1>,
          Future<T2>,
          Future<T3>,
          Future<T4>,
          Future<T5>,
          Future<T6>,
          Future<T7>,
          Future<T8>,
        ) {
  Future<(T1, T2, T3, T4, T5, T6, T7, T8)> get wait {
    final a = _Outcome($1);
    final b = _Outcome($2);
    final c = _Outcome($3);
    final d = _Outcome($4);
    final e = _Outcome($5);
    final f = _Outcome($6);
    final g = _Outcome($7);
    final h = _Outcome($8);
    return _allOf(
      [a, b, c, d, e, f, g, h],
      () => (
        a.value as T1,
        b.value as T2,
        c.value as T3,
        d.value as T4,
        e.value as T5,
        f.value as T6,
        g.value as T7,
        h.value as T8,
      ),
      () => (
        a.value,
        b.value,
        c.value,
        d.value,
        e.value,
        f.value,
        g.value,
        h.value,
      ),
      () => (
        a.error,
        b.error,
        c.error,
        d.error,
        e.error,
        f.error,
        g.error,
        h.error,
      ),
    );
  }
}

extension FutureRecord9<T1, T2, T3, T4, T5, T6, T7, T8, T9>
    on
        (
          Future<T1>,
          Future<T2>,
          Future<T3>,
          Future<T4>,
          Future<T5>,
          Future<T6>,
          Future<T7>,
          Future<T8>,
          Future<T9>,
        ) {
  Future<(T1, T2, T3, T4, T5, T6, T7, T8, T9)> get wait {
    final a = _Outcome($1);
    final b = _Outcome($2);
    final c = _Outcome($3);
    final d = _Outcome($4);
    final e = _Outcome($5);
    final f = _Outcome($6);
    final g = _Outcome($7);
    final h = _Outcome($8);
    final i = _Outcome($9);
    return _allOf(
      [a, b, c, d, e, f, g, h, i],
      () => (
        a.value as T1,
        b.value as T2,
        c.value as T3,
        d.value as T4,
        e.value as T5,
        f.value as T6,
        g.value as T7,
        h.value as T8,
        i.value as T9,
      ),
      () => (
        a.value,
        b.value,
        c.value,
        d.value,
        e.value,
        f.value,
        g.value,
        h.value,
        i.value,
      ),
      () => (
        a.error,
        b.error,
        c.error,
        d.error,
        e.error,
        f.error,
        g.error,
        h.error,
        i.error,
      ),
    );
  }
}
