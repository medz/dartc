// What one turn schedules runs after it, a
// [microtask](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/async/schedule_microtask.dart) before any
// [timer](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/async/timer.dart). A cancelled timer never runs,
// and an error that nobody handles goes to the
// [zone](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/async/zone.dart) it came from.
import 'dart:async';

void main() {
  runZoned(
    () {
      final never = Timer(Duration.zero, () => print('never'));
      Timer(Duration.zero, () {
        print('timer ${Zone.current[#name]} ${never.isActive}');
        scheduleMicrotask(() => throw StateError('from a timer'));
        Timer(Duration.zero, () {
          print('last');
          Future<void>.error(StateError('from a future'));
        });
      });
      scheduleMicrotask(() {
        print('first ${Zone.current[#name]}');
        scheduleMicrotask(() => print('third'));
        throw StateError('from a microtask');
      });
      scheduleMicrotask(() => print('second'));
      never.cancel();
      print('turn ${never.isActive}');
    },
    zoneValues: {#name: 'inner'},
    zoneSpecification: ZoneSpecification(
      handleUncaughtError: (self, parent, zone, error, trace) {
        print('$error, ${identical(self, zone)} ${zone[#name]}');
      },
    ),
  );
  print('outside ${Zone.current[#name]}');
}
