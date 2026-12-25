part of 'async.dart';

/// Calls back after a time, once or again and again.
abstract interface class Timer {
  factory(Duration duration, void Function() callback) {
    final zone = Zone._current;
    final registered = zone.registerCallback(callback);
    return zone.createTimer(
      duration,
      zone._interceptsTimers ? zone._fromAnywhere(registered) : registered,
    );
  }

  factory periodic(Duration duration, void Function(Timer timer) callback) {
    final zone = Zone._current;
    final registered = zone.registerUnaryCallback(callback);
    return zone.createPeriodicTimer(
      duration,
      zone._interceptsTimers
          ? (timer) => identical(Zone._current, zone)
                ? zone._guard(() => registered(timer))
                : zone.runUnaryGuarded(registered, timer)
          : registered,
    );
  }

  static void run(void Function() callback) => Timer(Duration.zero, callback);

  void cancel();
  int get tick;
  bool get isActive;
}

final class _OneShotTimer(
  Duration duration,
  final Zone _zone,
  final void Function() _callback,
) extends Alarm implements Timer {
  this {
    set(monotonicNanoseconds() + _nanoseconds(duration));
  }

  @override
  var tick = 0;

  @override
  bool get isActive => isSet;

  @override
  void ring() {
    tick = 1;
    _zone._start(_callback);
  }
}

/// Rings at multiples of its period after its start, without those that
/// passed while the program was busy.
final class _PeriodicTimer(
  Duration duration,
  final Zone _zone,
  final void Function(Timer timer) _callback,
) extends Alarm implements Timer {
  this : _period = _nanoseconds(duration), _start = monotonicNanoseconds() {
    set(_start + _period);
  }

  final int _period;
  final int _start;

  @override
  var tick = 0;

  @override
  bool get isActive => isSet;

  @override
  void ring() {
    final now = monotonicNanoseconds();
    if (_period == 0) {
      tick++;
      // Those that are due already come first.
      set(now);
    } else {
      tick = (now - _start) ~/ _period;
      set(_start + (tick + 1) * _period);
    }
    identical(_zone, Zone.root)
        ? _zone._start(() => _callback(this))
        : _zone.runUnaryGuarded(_callback, this);
  }
}

int _nanoseconds(Duration duration) =>
    duration.isNegative ? 0 : duration.inMicroseconds * 1000;
