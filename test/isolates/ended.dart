import 'dart:async';
import 'dart:io';
import 'dart:isolate';

/// The program fails if its first isolate is ended, whatever ends it.
void main(List<String> how) {
  exitCode = 3;
  switch (how.single) {
    case 'kill':
      Isolate.current.kill();
    case 'immediate':
      Isolate.current.kill(priority: Isolate.immediate);
    case 'timer':
      Timer(Duration.zero, Isolate.current.kill);
      Timer(const Duration(hours: 1), () {});
    case 'other':
      final first = Isolate.current;
      Isolate.spawn((_) => first.kill(), null);
      Timer(const Duration(hours: 1), () {});
    case 'exit':
      Isolate.exit();
    case 'nothing':
      break;
  }
}
