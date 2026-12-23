// A zone that handles `print` gets every line that code in it prints, also
// through functions that others call.
import 'dart:async';

void say(int n) {
  print('n $n');
  print(n);
  print('plain');
}

void main() {
  say(1);
  runZoned(
    () {
      say(2);
      Timer.run(() => say(3));
      [1, 2].forEach(print);
    },
    zoneSpecification: ZoneSpecification(
      print: (self, parent, zone, line) => parent.print(zone, '> $line'),
    ),
  );
  say(4);
  runZonedGuarded(() async {
    await null;
    throw 'lost';
  }, (e, s) => print('caught $e'));
}
