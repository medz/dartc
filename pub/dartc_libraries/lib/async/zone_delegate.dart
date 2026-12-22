part of 'async.dart';

/// The parent of a zone, for the handlers of that zone. Each operation names
/// the zone where it began.
///
/// The nearest zone with a handler of its own answers. The root zone answers
/// what is left.
final class ZoneDelegate._(final Zone _zone) {
  void handleUncaughtError(Zone zone, Object error, StackTrace stackTrace) {
    for (var at = _zone; at._parent != null; at = at._parent) {
      if (at._specification?.handleUncaughtError case final handler?) {
        return handler(at, at._parentDelegate, zone, error, stackTrace);
      }
    }
    scheduleFirst(_Failure(AsyncError(error, stackTrace)));
  }

  R run<R>(Zone zone, R Function() action) {
    for (var at = _zone; at._parent != null; at = at._parent) {
      if (at._specification?.run case final handler?) {
        return handler(at, at._parentDelegate, zone, action);
      }
    }
    return zone._enter(action);
  }

  R runUnary<R, T>(Zone zone, R Function(T argument) action, T argument) {
    for (var at = _zone; at._parent != null; at = at._parent) {
      if (at._specification?.runUnary case final handler?) {
        return handler(at, at._parentDelegate, zone, action, argument);
      }
    }
    return zone._enterUnary(action, argument);
  }

  R runBinary<R, T1, T2>(
    Zone zone,
    R Function(T1 argument1, T2 argument2) action,
    T1 argument1,
    T2 argument2,
  ) {
    for (var at = _zone; at._parent != null; at = at._parent) {
      if (at._specification?.runBinary case final handler?) {
        return handler(
          at,
          at._parentDelegate,
          zone,
          action,
          argument1,
          argument2,
        );
      }
    }
    return zone._enterBinary(action, argument1, argument2);
  }

  ZoneCallback<R> registerCallback<R>(Zone zone, R Function() callback) {
    for (var at = _zone; at._parent != null; at = at._parent) {
      if (at._specification?.registerCallback case final handler?) {
        return handler(at, at._parentDelegate, zone, callback);
      }
    }
    return callback;
  }

  ZoneUnaryCallback<R, T> registerUnaryCallback<R, T>(
    Zone zone,
    R Function(T) callback,
  ) {
    for (var at = _zone; at._parent != null; at = at._parent) {
      if (at._specification?.registerUnaryCallback case final handler?) {
        return handler(at, at._parentDelegate, zone, callback);
      }
    }
    return callback;
  }

  ZoneBinaryCallback<R, T1, T2> registerBinaryCallback<R, T1, T2>(
    Zone zone,
    R Function(T1, T2) callback,
  ) {
    for (var at = _zone; at._parent != null; at = at._parent) {
      if (at._specification?.registerBinaryCallback case final handler?) {
        return handler(at, at._parentDelegate, zone, callback);
      }
    }
    return callback;
  }

  AsyncError? errorCallback(Zone zone, Object error, StackTrace? stackTrace) {
    for (var at = _zone; at._parent != null; at = at._parent) {
      if (at._specification?.errorCallback case final handler?) {
        return handler(at, at._parentDelegate, zone, error, stackTrace);
      }
    }
    return null;
  }

  void scheduleMicrotask(Zone zone, void Function() callback) {
    for (var at = _zone; at._parent != null; at = at._parent) {
      if (at._specification?.scheduleMicrotask case final handler?) {
        return handler(at, at._parentDelegate, zone, callback);
      }
    }
    schedule(_Microtask(zone, callback));
  }

  Timer createTimer(Zone zone, Duration duration, void Function() callback) {
    for (var at = _zone; at._parent != null; at = at._parent) {
      if (at._specification?.createTimer case final handler?) {
        return handler(at, at._parentDelegate, zone, duration, callback);
      }
    }
    return _OneShotTimer(duration, zone, callback);
  }

  Timer createPeriodicTimer(
    Zone zone,
    Duration period,
    void Function(Timer timer) callback,
  ) {
    for (var at = _zone; at._parent != null; at = at._parent) {
      if (at._specification?.createPeriodicTimer case final handler?) {
        return handler(at, at._parentDelegate, zone, period, callback);
      }
    }
    return _PeriodicTimer(period, zone, callback);
  }

  void print(Zone zone, String line) {
    for (var at = _zone; at._parent != null; at = at._parent) {
      if (at._specification?.print case final handler?) {
        return handler(at, at._parentDelegate, zone, line);
      }
    }
    writeLine(line);
  }

  Zone fork(Zone zone, ZoneSpecification? specification, Map? zoneValues) {
    final values = zoneValues == null
        ? null
        : Map<Object?, Object?>.of(zoneValues);
    for (var at = _zone; at._parent != null; at = at._parent) {
      if (at._specification?.fork case final handler?) {
        return handler(at, at._parentDelegate, zone, specification, values);
      }
    }
    return Zone._(zone, specification, values);
  }
}
