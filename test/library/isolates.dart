import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';

import 'package:dartc/interop.dart';

// Each isolate has its own values of these variables.
int _rootCalls = 0;
int _workerCalls = 0;
final List<String> _kept = <String>[];

int _workerValue(int x) {
  _workerCalls++;
  final scratch = List<int>.generate(8, (i) => i + x);
  return _workerCalls * 1000 + scratch.first;
}

@Export<Void Function(Pointer<Uint8>, Uint32, Pointer<Uint8>, Pointer<Int64>)>(
  symbol: 'isolate_batch',
)
void isolateBatch(
  Pointer<Uint8> input,
  int length,
  Pointer<Uint8> upperOut,
  Pointer<Int64> extraOut,
) {
  _rootCalls++;
  final bytes = [for (var i = 0; i < length; i++) input[i]];
  _kept.add('call $_rootCalls: ${String.fromCharCodes(bytes)}');
  unawaited(_run(bytes, upperOut, extraOut, _rootCalls));
}

Future<void> _run(
  List<int> bytes,
  Pointer<Uint8> upperOut,
  Pointer<Int64> extraOut,
  int call,
) async {
  final upper = Isolate.run(
    () => [
      for (final b in bytes)
        switch (b) {
          >= 0x61 && <= 0x7a => b - 0x20,
          >= 0x41 && <= 0x5a => b,
          _ => 0,
        },
    ],
  );
  final values = Future.wait([
    Isolate.run(() => _workerValue(1)),
    Isolate.run(() => _workerValue(2)),
  ]);
  final result = await upper;
  for (var i = 0; i < result.length; i++) {
    upperOut[i] = result[i];
  }
  final both = await values;
  extraOut[0] = call;
  extraOut[1] = both[0];
  extraOut[2] = both[1];
  extraOut[3] = _workerCalls;
  extraOut[4] = _kept.length;
}

void _echo(SendPort receiver) => receiver.send(42);

@Export<Void Function(Pointer<Int64>)>(symbol: 'spawn_probe')
void spawnProbe(Pointer<Int64> out) {
  final port = ReceivePort();
  unawaited(
    port.first.then((message) {
      out.value = message as int;
      port.close();
    }),
  );
  Isolate.spawn(_echo, port.sendPort);
}

@Export<Int64 Function(Pointer<Int64>, Int64)>(symbol: 'run_error')
int runError(Pointer<Int64> out, int fail) {
  unawaited(_runError(out, fail));
  return 0;
}

Future<void> _runError(Pointer<Int64> out, int fail) async {
  try {
    final value = await Isolate.run(() {
      if (fail != 0) throw StateError('worker failed');
      return 7;
    });
    out.value = value;
  } on StateError {
    out.value = -1;
  }
}

// Neither worker can finish until both have opened their ports.
void _heldWorker(List<Object?> args) {
  final root = args[0] as SendPort;
  final id = args[1] as int;
  final gate = ReceivePort();
  root.send([id, gate.sendPort]);
  gate.first.then((_) {
    root.send([id, 'done']);
    gate.close();
  });
}

@Export<Void Function(Pointer<Int64>)>(symbol: 'parallel_probe')
void parallelProbe(Pointer<Int64> out) {
  unawaited(_parallel(out));
}

Future<void> _parallel(Pointer<Int64> out) async {
  final inbox = ReceivePort();
  final gates = <int, SendPort>{};
  final done = <int>{};
  final ready = Completer<void>();
  inbox.listen((message) {
    final list = message as List;
    final id = list[0] as int;
    if (list[1] is SendPort) {
      gates[id] = list[1] as SendPort;
      if (gates.length == 2) {
        for (final gate in gates.values) {
          gate.send('go');
        }
      }
    } else {
      done.add(id);
      if (done.length == 2) ready.complete();
    }
  });
  Isolate.spawn(_heldWorker, [inbox.sendPort, 1]);
  Isolate.spawn(_heldWorker, [inbox.sendPort, 2]);
  await ready.future;
  out.value = done.length;
  inbox.close();
}

int _entries = 0;

@Export<Int64 Function()>(symbol: 'first_call')
int firstCall() => ++_entries;

typedef Step = Int64 Function(Int64);
late final NativeCallable<Step> _step;

@Export<Pointer<NativeFunction<Step>> Function()>(symbol: 'make_step')
Pointer<NativeFunction<Step>> makeStep() {
  _step = NativeCallable<Step>.isolateLocal(
    (int n) => _entries + n,
    exceptionalReturn: -1,
  )..keepIsolateAlive = false;
  return _step.nativeFunction;
}

@Export<Void Function()>(symbol: 'close_step')
void closeStep() => _step.close();

@Export<Void Function(Pointer<Int64>)>(symbol: 'worker_callback')
void workerCallback(Pointer<Int64> out) {
  Isolate.run(() {
    _entries = 100;
    final step = makeStep().asFunction<int Function(int)>();
    final value = step(42);
    closeStep();
    return value;
  }).then((value) => out.value = value);
}

void _busy(SendPort started) {
  started.send(null);
  for (var i = 1; i != 0; i = i * 3 | 1) {}
}

// The call only returns if the worker's loop looks for the end.
@Export<Void Function(Pointer<Int64>)>(symbol: 'kill_busy')
void killBusy(Pointer<Int64> out) {
  unawaited(_killBusy(out));
}

Future<void> _killBusy(Pointer<Int64> out) async {
  final started = ReceivePort(), over = ReceivePort();
  final worker = await Isolate.spawn(
    _busy,
    started.sendPort,
    onExit: over.sendPort,
  );
  await started.first;
  worker.kill(priority: Isolate.immediate);
  await over.first;
  out.value = 1;
}

void _fail(int _) => throw StateError('failed');

@Export<Void Function(Pointer<Int64>)>()
void lifecycle(Pointer<Int64> out) {
  final messages = ReceivePort();
  out.value = 0;
  try {
    messages.sendPort.send(messages);
  } on ArgumentError {
    out.value = 4;
  }
  messages.listen((message) {
    if (message == null) {
      out.value += 2;
      messages.close();
    } else if (message is List && message.first.toString().contains('failed')) {
      out.value++;
    }
  });
  Isolate.spawn(
    _fail,
    0,
    onError: messages.sendPort,
    onExit: messages.sendPort,
  );
}

@Export<Void Function()>(symbol: 'end_root')
void endRoot() {
  Isolate.spawn(_echo, ReceivePort().sendPort);
  Isolate.exit();
}
