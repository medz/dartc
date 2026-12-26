import 'dart:async';
import 'dart:io';
import 'dart:isolate';

/// What the documentation comments of dart:io say about signals. What a signal
/// does is one for the process, so other isolates are part of it.
Future<void> main(List<String> arguments) async {
  // Unless all is done, or the signal ends the part that says so.
  exitCode = 1;
  switch (arguments) {
    case ['cancelled']:
      return cancelled();
    case ['ended']:
      return ended();
    case ['ignored']:
      await cancelled();
      exitCode = 0;
      return;
  }
  assert(
    await fails<SignalException>(() async => ProcessSignal.sigkill.watch()),
  );
  await arrives();
  await several();
  await repeated();
  await nothingRemains();
  await besideAnother();
  await shared();
  // SIGUSR1 has another number there.
  final byUser1 = Platform.isMacOS ? -30 : -10;
  for (final part in ['cancelled', 'ended']) {
    final ending = await Process.run(Platform.resolvedExecutable, [part]);
    assert(ending.exitCode == byUser1);
  }
  // A signal that was ignored before anyone listened is ignored again after.
  final ignoring = await Process.run('sh', [
    '-c',
    r'trap "" USR1; exec "$0" ignored',
    Platform.resolvedExecutable,
  ]);
  assert(ignoring.exitCode == 0);
  exitCode = 0;
}

Future<bool> fails<T>(Future<Object?> Function() body) async {
  try {
    await body();
  } on Object catch (error) {
    return error is T;
  }
  return false;
}

void send() {
  final isSent = Process.killPid(pid, ProcessSignal.sigusr1);
  assert(isSent);
}

/// A signal that someone listens to arrives, and does nothing else.
Future<void> arrives() async {
  for (var i = 0; i < 2; i++) {
    final arrival = ProcessSignal.sigusr1.watch().first;
    send();
    assert(await arrival == ProcessSignal.sigusr1);
  }
}

/// Each listener of an isolate gets a signal, also one that paused meanwhile,
/// and one that listens no more leaves it to the others.
Future<void> several() async {
  final signals = ProcessSignal.sigusr1.watch();
  assert(signals.isBroadcast);
  var heard = 0;
  final first = signals.listen((_) => heard++);
  final second = StreamIterator(signals);
  var arrival = second.moveNext();
  first.pause();
  send();
  assert(await arrival && heard == 0);
  first.resume();
  while (heard == 0) {
    await Future<void>.delayed(Duration.zero);
  }
  await first.cancel();
  arrival = second.moveNext();
  send();
  assert(await arrival && heard == 1);
  await second.cancel();
}

/// Each listener hears of each arrival, also where one of them sends the signal
/// again before the other could look.
Future<void> repeated() async {
  final signals = ProcessSignal.sigusr1.watch();
  var first = 0, second = 0;
  void hear(int all) {
    if (all == 1) send();
  }

  final listeners = [
    signals.listen((_) => hear(++first + second)),
    signals.listen((_) => hear(first + ++second)),
  ];
  send();
  final watch = Stopwatch()..start();
  while ((first < 2 || second < 2) && watch.elapsed.inSeconds < 10) {
    await Future<void>.delayed(Duration.zero);
  }
  assert(first == 2 && second == 2);
  for (final listener in listeners) {
    await listener.cancel();
  }
}

/// No descriptor stays open for one who listens no more.
Future<void> nothingRemains() async {
  int descriptors() => Directory('/dev/fd').listSync().length;
  final before = descriptors();
  await arrives();
  assert(descriptors() == before);
}

/// An isolate that was there before, and does not listen, changes nothing.
Future<void> besideAnother() async {
  final port = ReceivePort();
  final said = StreamIterator<Object?>(port);
  await Isolate.spawn(waiting, port.sendPort);
  assert(await said.moveNext());
  final wake = said.current as SendPort;
  await arrives();
  wake.send(null);
  assert(await said.moveNext());
  port.close();
}

/// Tells [port] where to wake it, and then that it woke.
void waiting(SendPort port) {
  final wake = ReceivePort();
  wake.first.then(port.send);
  port.send(wake.sendPort);
}

/// Every isolate that listens hears of a signal, and one that listens no more
/// leaves it to the others.
Future<void> shared() async {
  final port = ReceivePort();
  final said = StreamIterator<Object?>(port);
  await Isolate.spawn(listening, port.sendPort);
  assert(await said.moveNext());
  final stop = said.current as SendPort;
  final arrivals = StreamIterator(ProcessSignal.sigusr1.watch());
  // It listens from the first time that it asks.
  var arrival = arrivals.moveNext();
  for (var i = 0; i < 3; i++) {
    send();
    assert(await arrival);
    arrival = arrivals.moveNext();
    assert(await said.moveNext() && said.current == 'SIGUSR1');
  }
  stop.send(null);
  assert(await said.moveNext() && said.current == 'stopped');
  send();
  assert(await arrival);
  await arrivals.cancel();
  port.close();
}

/// Tells [port] where to stop it, of each arrival of SIGUSR1 until then, and
/// that it stopped.
void listening(SendPort port) {
  final stop = ReceivePort();
  final arrivals = ProcessSignal.sigusr1.watch().listen(
    (signal) => port.send('$signal'),
  );
  stop.first.then((_) async {
    await arrivals.cancel();
    port.send('stopped');
  });
  port.send(stop.sendPort);
}

/// Ends by SIGUSR1, unless that was ignored: it does again what it did before
/// once nobody listens.
Future<void> cancelled() async {
  final arrivals = StreamIterator(ProcessSignal.sigusr1.watch());
  final arrival = arrivals.moveNext();
  send();
  assert(await arrival);
  await arrivals.cancel();
  send();
}

/// Ends by SIGUSR1: an isolate that ends listens no more.
Future<void> ended() async {
  final port = ReceivePort(), end = ReceivePort();
  await Isolate.spawn(listeningToTheEnd, port.sendPort, onExit: end.sendPort);
  await port.first;
  await end.first;
  send();
}

void listeningToTheEnd(SendPort port) {
  ProcessSignal.sigusr1.watch().listen((_) {});
  port.send(null);
  Isolate.exit();
}
