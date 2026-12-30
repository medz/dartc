/// How `Isolate.kill` ends an isolate that never returns to its event loop, and
/// what still runs in one that does.
library;

import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

void check(bool holds, String claim) {
  if (!holds) throw StateError(claim);
}

void main() async {
  for (final (name, body) in [
    ('a loop', loops),
    ('a loop without a call', counts),
    ('a loop that makes its text longer', lengthens),
    ('a loop with longer and longer lists', replaces),
    ('a loop from a negative number', climbs),
    ('a loop of the libraries', endless),
    ('a loop that looks for an element', seeks),
    ('a loop that starts again', restarts),
    ('a loop around short ones', sums),
    ('a loop that makes its list longer', grows),
    ('a loop in a closure', closes),
    ('a loop that catches', catches),
    ('a loop in a call of the libraries', visits),
    ('calls', calls),
    ('calls of a closure', callsItself),
    ('tasks', tasks),
    ('awaits', awaits),
  ]) {
    await interrupts(name, body);
  }
  await atOnce();
  await othersStay();
  await dueTimers();
  await firstTasks();
  await laterMessages();
  await slowStarts();
  await Isolate.spawn(killsMain, Isolate.current);
  while (true) {}
}

/// Ends an isolate that has told that it runs.
Future<void> interrupts(String name, void Function(SendPort) body) async {
  final port = ReceivePort(), exit = ReceivePort();
  final isolate = await Isolate.spawn(body, port.sendPort);
  isolate.addOnExitListener(exit.sendPort, response: name);
  final heard = StreamIterator<Object?>(port);
  await heard.moveNext();
  isolate.kill(priority: Isolate.immediate);
  check(await exit.first == name, name);
  await Future<void>.delayed(Duration.zero);
  port.close();
  while (await heard.moveNext()) {
    check(heard.current == null, '$name: more code runs: ${heard.current}');
  }
}

void loops(SendPort port) {
  port.send(null);
  while (true) {}
}

var sum = 0;

void counts(SendPort port) {
  port.send(null);
  for (var i = 0; i < 1 << 62; i++) {
    sum ^= i;
  }
}

void endless(SendPort port) {
  port.send(null);
  Endless().forEach((_) => sum++);
}

void seeks(SendPort port) {
  port.send(null);
  if (Endless().where((v) => v == 2).isEmpty) sum++;
}

class Endless extends Iterable<int> implements Iterator<int> {
  @override
  Iterator<int> get iterator => this;

  @override
  int get current => 1;

  @override
  bool moveNext() => true;
}

void lengthens(SendPort port) {
  port.send(null);
  var text = 'a';
  for (var i = 0; i < text.length; i++) {
    text = text + 'x';
  }
}

void replaces(SendPort port) {
  port.send(null);
  var list = Uint8List(1);
  for (var i = 0; i < list.length; i++) {
    list = Uint8List(i + 2);
  }
}

void climbs(SendPort port) {
  port.send(null);
  for (var i = int.parse('-4611686018427387904'); i < 100; i++) {
    sum ^= i;
  }
}

void restarts(SendPort port) {
  port.send(null);
  var i = 0;
  while (i < 100) {
    sum ^= i;
    if (i == 50) {
      i = 0;
      continue;
    }
    i++;
  }
}

void sums(SendPort port) {
  final list = List.generate(100, (i) => i);
  port.send(null);
  while (true) {
    for (var i = 0; i < list.length; i++) {
      sum += list[i];
    }
  }
}

void grows(SendPort port) {
  final list = [1];
  port.send(null);
  for (var i = 0; i < list.length; i++) {
    list.add(list[i]);
  }
}

void closes(SendPort port) {
  void run(int start) {
    port.send(null);
    for (var i = start; ; i++) {
      if (i == -1) return;
    }
  }

  run(0);
}

void catches(SendPort port) {
  port.send(null);
  while (true) {
    try {
      while (true) {}
    } catch (_) {
      port.send('catch');
    } finally {
      port.send('finally');
    }
  }
}

void visits(SendPort port) {
  port.send(null);
  [1, 2, 3].forEach((_) {
    while (true) {}
  });
}

void calls(SendPort port) {
  port.send(null);
  sum = fibonacci(90);
}

int fibonacci(int n) => n < 2 ? n : fibonacci(n - 1) + fibonacci(n - 2);

void callsItself(SendPort port) {
  late final int Function(int) again;
  again = (n) => n < 2 ? n : again(n - 1) + again(n - 2);
  port.send(null);
  sum = again(90);
}

void tasks(SendPort port) {
  void again() => scheduleMicrotask(again);
  port.send(null);
  again();
}

Future<void> awaits(SendPort port) async {
  port.send(null);
  while (true) {
    await null;
  }
}

/// A kill right after the start, before the isolate has its mailbox, and one of
/// an isolate that has ended.
Future<void> atOnce() async {
  for (var i = 0; i < 200; i++) {
    final port = ReceivePort(), exit = ReceivePort();
    final isolate = await Isolate.spawn(
      i.isEven ? loops : returns,
      port.sendPort,
      onExit: exit.sendPort,
    );
    isolate.kill(priority: Isolate.immediate);
    await exit.first;
    isolate.kill(priority: Isolate.immediate);
    port.close();
  }
}

void returns(SendPort port) => port.send(null);

/// Neither a kill without the right to it nor one that waits for the next event
/// ends a loop.
Future<void> othersStay() async {
  final port = ReceivePort();
  final isolate = await Isolate.spawn(takesLong, port.sendPort);
  final heard = StreamIterator<Object?>(port);
  await heard.moveNext();
  Isolate(isolate.controlPort).kill(priority: Isolate.immediate);
  isolate.kill(priority: int.parse('1'));
  await heard.moveNext();
  check(heard.current == 'done', 'the loop goes on: ${heard.current}');
  port.close();
}

void takesLong(SendPort port) {
  port.send(null);
  final watch = Stopwatch()..start();
  while (watch.elapsedMilliseconds < 50) {}
  port.send('done');
}

/// Timers that are due do not run after a kill, but the tasks of the event do.
Future<void> dueTimers() async {
  for (final priority in [Isolate.immediate, Isolate.beforeNextEvent]) {
    final port = ReceivePort(), exit = ReceivePort();
    await Isolate.spawn(killsItself, (
      port.sendPort,
      priority,
    ), onExit: exit.sendPort);
    await exit.first;
    port.close();
    final heard = await port.toList();
    final isNow = priority == Isolate.immediate;
    check('$heard' == (isNow ? '[]' : '[rest, task]'), '$priority: $heard');
  }
}

void killsItself((SendPort, int) given) {
  final (port, priority) = given;
  Timer.run(() {
    scheduleMicrotask(() => port.send('task'));
    Isolate.current.kill(priority: priority);
    port.send('rest');
  });
  Timer.run(() => port.send('a timer'));
}

/// A pause that comes while a timer runs leaves the isolate able to hear.
Future<void> laterMessages() async {
  final port = ReceivePort(), heard = StreamIterator(port);
  final isolate = await Isolate.spawn(answersLater, port.sendPort);
  await heard.moveNext();
  final SendPort there = heard.current;
  await heard.moveNext();
  isolate.resume(heard.current as Capability);
  await Future<void>.delayed(const Duration(milliseconds: 50));
  there.send('hello');
  final isHeard = await heard.moveNext().timeout(
    const Duration(seconds: 2),
    onTimeout: () => false,
  );
  check(isHeard && heard.current == 'hello', 'nothing heard after a pause');
  isolate.kill();
  await heard.cancel();
}

void answersLater(SendPort port) {
  final own = ReceivePort()..listen(port.send);
  port.send(own.sendPort);
  Timer(
    const Duration(milliseconds: 20),
    () => port.send(Isolate.current.pause()),
  );
}

/// What an isolate starts with is read first, with hash codes of the program.
Future<void> slowStarts() async {
  for (var wait = 0; wait < 10; wait++) {
    final exit = ReceivePort();
    final isolate = await Isolate.spawn(goesOn, {
      for (var i = 0; i < 5; i++) Slow(i),
    }, onExit: exit.sendPort);
    await Future<void>.delayed(Duration(milliseconds: wait));
    isolate.kill(priority: Isolate.immediate);
    await exit.first;
  }
}

void goesOn(Object? _) {
  while (true) {}
}

class Slow {
  final int value;

  Slow(this.value);

  @override
  int get hashCode {
    var hash = value;
    for (var i = int.parse('1000000'); i > 0; i--) {
      hash = (hash * 31 + i) & 0xfffffff;
    }
    return hash;
  }

  @override
  bool operator ==(Object other) => other is Slow && other.value == value;
}

/// The start is an event, whose tasks also run.
Future<void> firstTasks() async {
  final port = ReceivePort(), exit = ReceivePort();
  await Isolate.spawn(killsAtStart, port.sendPort, onExit: exit.sendPort);
  await exit.first;
  port.close();
  final heard = await port.toList();
  check('$heard' == '[rest, task]', 'at the start: $heard');
}

void killsAtStart(SendPort port) {
  scheduleMicrotask(() => port.send('task'));
  Timer.run(() => port.send('a timer'));
  Isolate.current.kill();
  port.send('rest');
}

void killsMain(Isolate main) {
  print('all is well');
  main.kill(priority: Isolate.immediate);
}
