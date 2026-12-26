part of 'async.dart';

/// Runs [body] in a new child of the current zone.
R runZoned<R>(
  R Function() body, {
  Map<Object?, Object?>? zoneValues,
  ZoneSpecification? zoneSpecification,
  @Deprecated('Use runZonedGuarded instead') Function? onError,
}) {
  if (onError == null) {
    return Zone._current
        .fork(specification: zoneSpecification, zoneValues: zoneValues)
        .run(body);
  }
  return runZonedGuarded(
    body,
    switch (onError) {
      void Function(Object, StackTrace) both => both,
      void Function(Object) one => (error, _) => one(error),
      _ => throw _badErrorHandler(onError),
    },
    zoneValues: zoneValues,
    zoneSpecification: zoneSpecification,
  ) as R;
}

/// Runs [body] in a new child of the current zone whose errors go to
/// [onError], those that [body] throws at once included.
R? runZonedGuarded<R>(
  R Function() body,
  void Function(Object error, StackTrace stack) onError, {
  Map<Object?, Object?>? zoneValues,
  ZoneSpecification? zoneSpecification,
}) {
  final outside = Zone._current;
  final zone = outside.fork(
    zoneValues: zoneValues,
    specification: ZoneSpecification.from(
      zoneSpecification ?? const ZoneSpecification(),
      handleUncaughtError: (_, outer, inner, error, stackTrace) {
        // What [onError] throws is an error of the zones around this one.
        if (_thrownBy(() => outside.runBinary(onError, error, stackTrace))
            case final thrown?) {
          final isSame = identical(thrown.error, error);
          outer.handleUncaughtError(
            inner,
            thrown.error,
            isSame ? stackTrace : thrown.stackTrace,
          );
        }
      },
    ),
  );
  try {
    return zone.run(body);
  } catch (error, stackTrace) {
    onError(error, stackTrace);
    return null;
  }
}

AsyncError? _thrownBy(void Function() action) {
  try {
    action();
  } catch (error, stackTrace) {
    return AsyncError(error, stackTrace);
  }
  return null;
}

/// The surroundings that code and what it schedules run in.
final class Zone {
  const new _root()
    : _parent = null,
      _specification = null,
      _values = null,
      _interceptsMicrotasks = false;

  new _(Zone this._parent, this._specification, Map<Object?, Object?>? values)
    : _values = values,
      _interceptsMicrotasks =
          _parent._interceptsMicrotasks ||
          _specification?.scheduleMicrotask != null {
    if (_specification?.print != null) {
      printLine = (line) => _current.print(line);
    }
  }

  final Zone? _parent;
  final ZoneSpecification? _specification;
  final Map<Object?, Object?>? _values;

  /// Whether a handler wants to see each microtask.
  final bool _interceptsMicrotasks;

  static const Zone root = Zone._root();

  static Zone _current = root;

  static Zone get current => _current;

  Zone? get parent => _parent;

  ZoneDelegate get _parentDelegate => ZoneDelegate._(_parent!);

  Zone get errorZone {
    var zone = this;
    while (zone._parent != null &&
        zone._specification?.handleUncaughtError == null) {
      zone = zone._parent;
    }
    return zone;
  }

  bool inSameErrorZone(Zone otherZone) =>
      identical(this, otherZone) || identical(errorZone, otherZone.errorZone);

  R _enter<R>(R Function() action) {
    final outer = _current;
    if (identical(outer, this)) return action();
    _current = this;
    try {
      return action();
    } finally {
      _current = outer;
    }
  }

  /// Whether a handler wants to see each timer.
  bool get _interceptsTimers {
    for (var at = this; at._parent != null; at = at._parent) {
      final own = at._specification;
      if (own?.createTimer != null || own?.createPeriodicTimer != null) {
        return true;
      }
    }
    return false;
  }

  /// What a handler gets for [registered]. The handler can call it from
  /// anywhere, or have a zone run it, which then is in this one already.
  void Function() _fromAnywhere(void Function() registered) =>
      () => identical(_current, this)
      ? _guard(registered)
      : runGuarded(registered);

  void _guard(void Function() action) {
    try {
      action();
    } catch (error, stackTrace) {
      handleUncaughtError(error, stackTrace);
    }
  }

  /// Runs what the event loop calls. An error in the root zone leaves the loop
  /// and so ends the program, unless something wants to know of it.
  void _start(void Function() action) {
    if (identical(this, root) && onUncaughtError == null) return _enter(action);
    runGuarded(action);
  }

  R _enterUnary<R, T>(R Function(T) action, T argument) {
    final outer = _current;
    if (identical(outer, this)) return action(argument);
    _current = this;
    try {
      return action(argument);
    } finally {
      _current = outer;
    }
  }

  R _enterBinary<R, T1, T2>(R Function(T1, T2) action, T1 first, T2 second) {
    final outer = _current;
    if (identical(outer, this)) return action(first, second);
    _current = this;
    try {
      return action(first, second);
    } finally {
      _current = outer;
    }
  }

  void handleUncaughtError(Object error, StackTrace stackTrace) =>
      _handleUncaughtError(this, error, stackTrace);

  Zone fork({
    ZoneSpecification? specification,
    Map<Object?, Object?>? zoneValues,
  }) => _fork(this, specification, zoneValues);

  R run<R>(R Function() action) => _run(this, action);

  R runUnary<R, T>(R Function(T argument) action, T argument) =>
      _runUnary(this, action, argument);

  R runBinary<R, T1, T2>(
    R Function(T1 argument1, T2 argument2) action,
    T1 argument1,
    T2 argument2,
  ) => _runBinary(this, action, argument1, argument2);

  void runGuarded(void Function() action) {
    try {
      run(action);
    } catch (error, stackTrace) {
      handleUncaughtError(error, stackTrace);
    }
  }

  void runUnaryGuarded<T>(void Function(T) action, T argument) {
    try {
      runUnary(action, argument);
    } catch (error, stackTrace) {
      handleUncaughtError(error, stackTrace);
    }
  }

  void runBinaryGuarded<T1, T2>(
    void Function(T1, T2) action,
    T1 argument1,
    T2 argument2,
  ) {
    try {
      runBinary(action, argument1, argument2);
    } catch (error, stackTrace) {
      handleUncaughtError(error, stackTrace);
    }
  }

  ZoneCallback<R> registerCallback<R>(R Function() callback) =>
      _registerCallback(this, callback);

  ZoneUnaryCallback<R, T> registerUnaryCallback<R, T>(R Function(T) callback) =>
      _registerUnaryCallback(this, callback);

  ZoneBinaryCallback<R, T1, T2> registerBinaryCallback<R, T1, T2>(
    R Function(T1, T2) callback,
  ) => _registerBinaryCallback(this, callback);

  ZoneCallback<R> bindCallback<R>(R Function() callback) {
    final registered = registerCallback(callback);
    return () => run(registered);
  }

  ZoneUnaryCallback<R, T> bindUnaryCallback<R, T>(R Function(T) callback) {
    final registered = registerUnaryCallback(callback);
    return (argument) => runUnary(registered, argument);
  }

  ZoneBinaryCallback<R, T1, T2> bindBinaryCallback<R, T1, T2>(
    R Function(T1, T2) callback,
  ) {
    final registered = registerBinaryCallback(callback);
    return (argument1, argument2) =>
        runBinary(registered, argument1, argument2);
  }

  void Function() bindCallbackGuarded(void Function() callback) {
    final registered = registerCallback(callback);
    return () => runGuarded(registered);
  }

  void Function(T) bindUnaryCallbackGuarded<T>(void Function(T) callback) {
    final registered = registerUnaryCallback(callback);
    return (argument) => runUnaryGuarded(registered, argument);
  }

  void Function(T1, T2) bindBinaryCallbackGuarded<T1, T2>(
    void Function(T1, T2) callback,
  ) {
    final registered = registerBinaryCallback(callback);
    return (argument1, argument2) =>
        runBinaryGuarded(registered, argument1, argument2);
  }

  AsyncError? errorCallback(Object error, StackTrace? stackTrace) =>
      _errorCallback(this, error, stackTrace);

  void scheduleMicrotask(void Function() callback) =>
      _scheduleMicrotask(this, callback);

  Timer createTimer(Duration duration, void Function() callback) =>
      _createTimer(this, duration, callback);

  Timer createPeriodicTimer(
    Duration period,
    void Function(Timer timer) callback,
  ) => _createPeriodicTimer(this, period, callback);

  void print(String line) => _print(this, line);

  dynamic operator [](Object? key) {
    for (Zone? zone = this; zone != null; zone = zone._parent) {
      final values = zone._values;
      if (values == null) continue;
      final value = values[key];
      if (value != null || values.containsKey(key)) return value;
    }
    return null;
  }
}
