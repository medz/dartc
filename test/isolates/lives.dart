/// How isolates start, are controlled and end.
library;

import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

void check(bool holds, String claim) {
  if (!holds) throw StateError(claim);
}

/// The messages of a port until [isLast] of one.
Future<List<Object?>> until(
  ReceivePort port,
  bool Function(Object? message) isLast,
) async {
  final all = <Object?>[];
  await for (final message in port) {
    all.add(message);
    if (isLast(message)) break;
  }
  return all;
}

var variable = 1;
final later = [variable];

void changes(SendPort port) {
  variable++;
  later.add(3);
  port.send((variable, later));
}

/// Each isolate has its own variables.
Future<void> variables() async {
  variable = 5;
  final port = ReceivePort();
  await Isolate.spawn(changes, port.sendPort);
  final (int number, List<int> list) = await port.first as (int, List<int>);
  check(number == 2 && '$list' == '[2, 3]', 'variables start again: $list');
  check(variable == 5 && later.length == 1, 'variables are not shared');
}

void answers(SendPort port) {
  final own = ReceivePort();
  port.send(own.sendPort);
  own.listen((message) {
    port.send('$message');
    if (message == null) own.close();
  });
}

/// An isolate lives until it has no open port, then answers who asked.
Future<void> ends() async {
  final port = ReceivePort();
  final isolate = await Isolate.spawn(answers, port.sendPort, debugName: 'it');
  check(isolate.debugName == 'it', 'the name');
  for (final last in ['gone', 'over']) {
    final response = List.filled(3000, last);
    isolate.addOnExitListener(port.sendPort, response: response);
  }
  SendPort? other;
  final heard = <Object?>[];
  await for (final message in port) {
    if (message is SendPort) {
      (other = message)
        ..send(1)
        ..send(null);
    } else {
      if (message is List<String>) {
        check(message.length == 3000, 'all of the response');
        heard.add(message.last);
        break;
      }
      heard.add(message);
    }
  }
  check('$heard' == '[1, null, over]', 'the last response: $heard');
  other!.send('nobody is there');
}

void counts(SendPort port) {
  var count = 0;
  Timer.periodic(const Duration(milliseconds: 1), (_) => port.send(++count));
}

Future<void> controls() async {
  final port = ReceivePort(), pings = ReceivePort(), exit = ReceivePort();
  final isolate = await Isolate.spawn(
    counts,
    port.sendPort,
    paused: true,
    onExit: exit.sendPort,
  );
  final answers = StreamIterator<Object?>(pings);
  Future<Object?> ping(Object? response) async {
    isolate.ping(pings.sendPort, response: response);
    await answers.moveNext();
    return answers.current;
  }

  var count = 0;
  final first = Completer<void>();
  port.listen((_) {
    if (count++ == 0) first.complete();
  });
  check(await ping('alive') == 'alive', 'a paused isolate answers');
  final simple = <Object?>[null, true, 1.5, Capability(), port.sendPort];
  simple.add({
    'more': simple,
    2: <Object>{int},
  });
  check((await ping(simple) as List).length == 6, 'simple values');
  for (final other in [
    isolate,
    Object(),
    ping,
    [Duration.zero],
    {1: port},
  ]) {
    for (final ask in [
      () => isolate.ping(pings.sendPort, response: other),
      () => isolate.addOnExitListener(pings.sendPort, response: other),
    ]) {
      try {
        ask();
        check(false, '$other is a response');
      } on ArgumentError {
        // Only simple values can be one.
      }
    }
  }
  check(count == 0, 'a paused isolate does not start');
  isolate.resume(isolate.pauseCapability!);
  await first.future;
  final pause = isolate.pause(), again = Capability();
  isolate
    ..pause(again)
    ..pause(again);
  await ping(1);
  final before = count;
  isolate.resume(pause);
  await Future<void>.delayed(const Duration(milliseconds: 20));
  check(count == before, 'each pause has to end');
  Isolate(isolate.controlPort)
    ..kill()
    ..pause();
  check(await ping(2) == 2, 'only who has the capability can end it');
  isolate
    ..resume(again)
    ..kill();
  check(await exit.first == null, 'killed');
  port.close();
  await answers.cancel();
}

void fails(SendPort port) {
  scheduleMicrotask(() => throw StateError('first'));
  Timer.run(() => throw StateError('second'));
  Timer(const Duration(milliseconds: 5), () => port.send('went on'));
}

void failsWithZero(void _) => throw 'before\x00after';

void failsWithoutText(void _) => Error.throwWithStackTrace(NoText(), NoText());

final class NoText() implements StackTrace {
  @override
  String toString() => throw this;
}

Future<void> errors() async {
  for (final isFatal in [true, false]) {
    final port = ReceivePort();
    final isolate = await Isolate.spawn(
      fails,
      port.sendPort,
      paused: true,
      errorsAreFatal: isFatal,
      onExit: port.sendPort,
    );
    final heard = <String>[];
    final errors = isolate.errors.listen(
      null,
      onError: (Object e) => heard.add('$e'),
    );
    isolate.resume(isolate.pauseCapability!);
    final said = await until(port, (message) => message == null);
    await errors.cancel();
    check(
      '$heard $said' ==
          (isFatal
              ? '[Bad state: first] [null]'
              : '[Bad state: first, Bad state: second] [went on, null]'),
      'errors: $heard $said',
    );
  }
  // Nobody listens, so it goes to the standard error stream.
  final port = ReceivePort();
  await Isolate.spawn(failsWithZero, null, onExit: port.sendPort);
  check(await port.first == null, 'an error with a zero in its text');

  final texts = ReceivePort();
  await Isolate.spawn(failsWithoutText, null, onError: texts.sendPort);
  final [Object? error, Object? trace] = await texts.first as List<Object?>;
  check(error is String && trace is String, 'an error without a text');
}

void leaves(SendPort port) {
  try {
    Isolate.exit(port, 'result');
  } finally {
    port.send('finally');
  }
}

// Emulated x64 loses the signal if a frame saves two registers where the stack
// ends.
int deep(int n) => deep(n + 1) * 3 ^ 5;

Future<void> results() async {
  final port = ReceivePort();
  await Isolate.spawn(leaves, port.sendPort, onExit: port.sendPort);
  final said = await until(port, (message) => message == null);
  check('$said' == '[result, null]', 'no code runs after exit: $said');

  final base = 20;
  check(await Isolate.run(() => base + 1) == 21, 'a captured variable');
  check((await Isolate.run(() async => [base])).single == 20, 'a future');
  Future<Object> failure(FutureOr<void> Function() action) async {
    try {
      await Isolate.run(action);
    } catch (error) {
      return error;
    }
    throw StateError('Nothing was thrown.');
  }

  check(await failure(() => throw FormatException('x')) is FormatException, '');
  check(await failure(() => Isolate.exit()) is RemoteError, 'without a result');
  final lost = await failure(() {
    Future<void>.error('lost');
    return Completer<void>().future;
  });
  check('$lost' == 'lost' && lost is RemoteError, 'an error nobody handles');
  check(await failure(() => port.close()) is ArgumentError, 'a port captured');
}

void burrows(SendPort port) {
  try {
    port.send(deep(1));
  } on StackOverflowError {
    port.send('caught');
  } finally {
    port.send('finally');
  }
}

/// [An exhausted stack](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L12672-L12679)
/// ends only its isolate, whatever that says of errors, and all who listen hear
/// of it.
Future<void> exhaustion() async {
  final port = ReceivePort();
  await Isolate.spawn(
    burrows,
    port.sendPort,
    errorsAreFatal: false,
    onError: port.sendPort,
    onExit: port.sendPort,
  );
  final said = await until(port, (message) => message == null);
  if (said case [[String _, String _], null]) return;
  throw StateError('an exhausted stack: $said');
}

void burrowsLater(SendPort port) {
  // It has waited for events, and nobody handles this message.
  final own = ReceivePort();
  Timer(const Duration(milliseconds: 1), () {
    own.sendPort.send(Uint8List(1 << 20));
    port.send(deep(1));
  });
}

/// The files and the memory of an isolate go also when its stack ends.
Future<void> remains() async {
  Future<(int, int)> after(int count) async {
    for (var i = 0; i < count; i++) {
      final port = ReceivePort();
      await Isolate.spawn(
        burrowsLater,
        port.sendPort,
        onError: port.sendPort,
        onExit: port.sendPort,
      );
      await until(port, (message) => message == null);
    }
    return (open(), ProcessInfo.currentRss);
  }

  final (files, bytes) = await after(10);
  final (more, grown) = await after(40);
  check(more - files < 20, 'files stay open: ${more - files}');
  check(grown - bytes < 20 << 20, 'memory grew by ${grown - bytes}');
}

/// Who still has the ports of an isolate that ended reaches no later one.
Future<void> successors() async {
  final port = ReceivePort(), heard = StreamIterator<Object?>(port);
  final old = <(Isolate, SendPort)>[], stale = Capability();
  for (var i = 0; i < 20; i++) {
    final isolate = await Isolate.spawn(answers, port.sendPort);
    await heard.moveNext();
    final own = heard.current as SendPort;
    for (final (isolate, own) in old) {
      own.send('stale');
      isolate
        ..ping(port.sendPort, response: 'stale')
        ..pause(stale)
        ..addOnExitListener(port.sendPort, response: 'stale')
        ..kill();
      check(own != port.sendPort, 'ports differ');
    }
    check(old.every((other) => other.$2 != own), 'each has its own port');
    isolate.addOnExitListener(port.sendPort, response: 'over');
    own
      ..send(i)
      ..send(null);
    for (final expected in ['$i', 'null', 'over']) {
      await heard.moveNext();
      check(heard.current == expected, '${heard.current}, not $expected');
    }
    old.add((isolate, own));
  }
  await heard.cancel();
}

/// Isolates that live at the same time are woken each for itself, also with what
/// exhausted stacks left at the same time.
Future<void> neighbours() async {
  final ends = ReceivePort(), ended = StreamIterator<Object?>(ends);
  final none = (ReceivePort()..close()).sendPort;
  for (var i = 0; i < 8; i++) {
    await Isolate.spawn(burrowsLater, none, onExit: ends.sendPort);
  }
  for (var i = 0; i < 8; i++) {
    await ended.moveNext();
  }
  await ended.cancel();
  final port = ReceivePort(), heard = StreamIterator<Object?>(port);
  final all = <SendPort>[];
  for (var i = 0; i < 8; i++) {
    await Isolate.spawn(answers, port.sendPort);
    await heard.moveNext();
    all.add(heard.current as SendPort);
  }
  for (final (i, own) in all.indexed) {
    own.send(i);
    await heard.moveNext();
    check(heard.current == '$i', '${heard.current}, not $i');
  }
  for (final own in all) {
    own.send(null);
  }
  await heard.cancel();
}

/// Starts a process that lasts a little.
Future<Process> lasting() =>
    Process.start(Platform.resolvedExecutable, ['lasts']);

/// Ends while it has a file open and waits for a process, a pipe and sockets.
void leavesFiles(bool isExhausted) async {
  final file = File(Platform.resolvedExecutable).openSync();
  final process = await lasting();
  unawaited(process.exitCode);
  process.stdout.listen(null);
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final accepted = server.first;
  final socket = await Socket.connect(server.address, server.port);
  socket.listen(null);
  (await accepted).listen(null);
  // All waits begin before this.
  Timer(const Duration(milliseconds: 1), () {
    file.readByteSync();
    isExhausted ? deep(1) : Isolate.exit();
  });
}

/// What an ended isolate waited for is closed and tells none that lives.
Future<void> strangers() async {
  for (final isExhausted in [false, true]) {
    final before = open();
    final ends = ReceivePort(), ended = StreamIterator<Object?>(ends);
    for (var i = 0; i < 8; i++) {
      await Isolate.spawn(leavesFiles, isExhausted, onExit: ends.sendPort);
    }
    for (var i = 0; i < 8; i++) {
      await ended.moveNext();
      check(ended.current == null, 'the end');
    }
    await ended.cancel();
    final more = open() - before;
    check(more < 40, '$more files stay open, exhausted: $isExhausted');
    final port = ReceivePort(), heard = StreamIterator<Object?>(port);
    final all = <SendPort>[];
    for (var i = 0; i < 8; i++) {
      await Isolate.spawn(answers, port.sendPort, onError: port.sendPort);
      await heard.moveNext();
      all.add(heard.current as SendPort);
    }
    // Its end is after that of the others.
    await (await lasting()).exitCode;
    for (final (i, own) in all.indexed) {
      own.send(i);
      await heard.moveNext();
      check(heard.current == '$i', '${heard.current}, not $i');
    }
    for (final own in all) {
      own.send(null);
    }
    await heard.cancel();
  }
}

/// What an isolate had goes with it, also what it said last.
Future<void> memory() async {
  const count = 2000;
  Future<int> after(int count) async {
    for (var i = 0; i < count; i++) {
      await Isolate.run(() => i);
    }
    return ProcessInfo.currentRss;
  }

  final before = await after(count ~/ 10), grown = await after(count) - before;
  // Less than half of the smallest page for each.
  check(grown < count * 2048, 'memory grew by $grown');
}

int work(int seed) {
  var texts = <String>[];
  for (var i = 0; i < 20000; i++) {
    if (i % 100 == 0) texts = [];
    texts.add('$seed $i');
  }
  return texts.length + seed;
}

/// Heaps are collected at the same time.
Future<void> many() async {
  for (var round = 0; round < 5; round++) {
    final results = await Future.wait([
      for (var i = 0; i < 20; i++) Isolate.run(() => work(i)),
    ]);
    check(
      '$results' == '${[for (var i = 0; i < 20; i++) 100 + i]}',
      'results: $results',
    );
  }
}

/// How many files or, on Windows, handles the program has.
int open() {
  if (!Platform.isWindows) {
    return Directory('/dev/fd').listSync(followLinks: false).length;
  }
  final system = DynamicLibrary.open('kernel32.dll');
  final count = system
      .lookupFunction<
        Pointer<Uint32> Function(Uint32, IntPtr),
        Pointer<Uint32> Function(int, int)
      >('LocalAlloc')(0, 4);
  const thisProcess = -1;
  final isKnown = system
      .lookupFunction<
        Int32 Function(IntPtr, Pointer<Uint32>),
        int Function(int, Pointer<Uint32>)
      >('GetProcessHandleCount')(thisProcess, count);
  check(isKnown != 0, 'the number of handles');
  final result = count.value;
  system.lookupFunction<
    IntPtr Function(Pointer<Uint32>),
    int Function(Pointer<Uint32>)
  >('LocalFree')(count);
  return result;
}

/// What an isolate has open ends with it.
Future<void> files() async {
  final before = open();
  for (var i = 0; i < 50; i++) {
    await Isolate.run(() => i);
  }
  final more = open() - before;
  check(more < 25, 'files stay open: $more');
  final file = File(Platform.resolvedExecutable).openSync();
  try {
    (ReceivePort()..close()).sendPort.send(file);
    throw StateError('Another isolate got an open file.');
  } on ArgumentError {
    file.closeSync();
  }
}

Future<void> main(List<String> arguments) async {
  if (arguments.isNotEmpty) return sleep(const Duration(milliseconds: 300));
  await variables();
  // This one can have the memory of the first.
  await variables();
  await ends();
  await controls();
  await errors();
  await results();
  await exhaustion();
  await remains();
  await successors();
  await neighbours();
  await strangers();
  await memory();
  await many();
  await files();
  check(await Isolate.run(() => Isolate.current.debugName) == null, 'no name');
  // The program ends with this isolate, whatever others do.
  await Isolate.spawn(counts, (ReceivePort()..close()).sendPort);
}
