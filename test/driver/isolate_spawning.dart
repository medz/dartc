/// Programs that start isolates.
const spawningPrograms = {
  'typed storage can change class inside a copied field': r'''
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

@Native<Pointer<Uint8> Function(IntPtr)>(symbol: 'malloc')
external Pointer<Uint8> allocate(int length);

@Native<Void Function(Pointer<Uint8>)>(symbol: 'free')
external void release(Pointer<Uint8> address);

final class Buffer(final Uint8List bytes);

void read((SendPort, Buffer) request) {
  final (reply, buffer) = request;
  reply.send(buffer.bytes[0]);
}

Future<void> main() async {
  final port = ReceivePort(), address = allocate(1);
  try {
    address.value = 41;
    final bytes = address.asTypedList(1);
    await Isolate.spawn(read, (port.sendPort, Buffer(bytes)));
    address.value = 99;
    print(await port.first);
  } finally {
    port.close();
    release(address);
  }
}
''',
  'Expandos retain entries for reachable copied keys': r'''
import 'dart:isolate';

class Key {
  final int id;
  const Key(this.id);
  // Different keys compare equal; Expando still uses their identities.
  @override
  bool operator ==(Object other) => other is Key;
  @override
  int get hashCode => 0;
}

Future<List<Object?>> roundTrip(List<Object?> graph) => Isolate.run(() => graph);

Future<void> main() async {
  final k = Key(0), e = Expando<int>()..[k] = 1;
  final back = await Isolate.run(() => [k, e]);
  print((back[1] as Expando<int>)[back[0] as Key]);

  // For every root set, compute the least set closed under the two Expandos.
  for (final next in [[1, 2, 0], [1, 0, 2]]) {
    for (var mask = 0; mask < 8; mask++) {
      final keys = List.generate(3, Key.new);
      final edges = [Expando<Key>(), Expando<Key>()];
      for (var i = 2; i >= 0; i--) edges[i % 2][keys[i]] = keys[next[i]];
      final roots = {for (var i = 0; i < 3; i++) if (mask & (1 << i) != 0) i};
      final graph = await roundTrip([
        edges, [for (final i in roots) [keys[i]]],
        [for (final key in keys) WeakReference(key)],
      ]);
      final reachable = {...roots};
      for (final i in roots) {
        var j = next[i];
        while (reachable.add(j)) j = next[j];
      }
      final copies = graph[0] as List<Expando<Key>>;
      final refs = graph[2] as List<WeakReference<Key>>;
      for (var i = 0; i < keys.length; i++) {
        final key = refs[i].target;
        if (reachable.contains(i)
            ? key == null || copies[i % 2][key]?.id != next[i]
            : key != null) throw StateError('edges $next, roots $mask, key $i');
      }
    }
  }
  print('all root sets');

  const fixed = Key(42);
  final shared = await roundTrip([fixed, Expando<int>()..[fixed] = 1]);
  print((shared.last as Expando<int>)[fixed]);

  final port = RawReceivePort();
  final dead = Expando<int>()..[port] = 2;
  final value = Expando<RawReceivePort>()..[k] = port;
  await roundTrip([dead, value]);
  try {
    await roundTrip([k, value]);
  } on ArgumentError {
    print('refused reachable value');
  }
  port.close();
}
''',
  'talking to isolates': r'''
import 'dart:isolate';

class Request {
  final int number;
  final SendPort reply;
  Request(this.number, this.reply);
}

/// Answers requests until it is told to stop.
void server(SendPort parent) {
  final requests = ReceivePort();
  parent.send(requests.sendPort);
  requests.listen((message) {
    if (message is Request) {
      message.reply.send([message.number, message.number * message.number]);
    } else {
      requests.close();
    }
  });
}

class Box {
  static void report(SendPort port) => port.send(Isolate.current.debugName);
}

void main() async {
  final port = ReceivePort();
  final messages = port.asBroadcastStream();
  final isolate = await Isolate.spawn(server, port.sendPort);
  print(isolate.controlPort == Isolate.current.controlPort);
  final requests = await messages.first as SendPort;
  for (var i = 1; i <= 3; i++) {
    requests.send(Request(i, port.sendPort));
    print(await messages.first);
  }
  requests.send('stop');

  for (final entry in <void Function(SendPort)>[
    Box.report,
    (port) => port.send(Isolate.current.debugName),
  ]) {
    await Isolate.spawn(entry, port.sendPort);
    print(await messages.first);
  }
  await Isolate.spawn(Box.report, port.sendPort, debugName: 'worker');
  print(await messages.first);
  print(Isolate.current.debugName);
  port.close();
}
''',
  'many isolates at once': r'''
import 'dart:isolate';

/// Adds up numbers, making garbage as it goes.
void work(List<Object> message) {
  final [SendPort port, int index, int count] = message as List;
  var sum = 0;
  final lists = <List<int>>[];
  for (var i = 0; i < count; i++) {
    lists.add(List.filled(8, i));
    if (lists.length > 50) lists.clear();
    sum += i * index;
  }
  port.send([index, sum, '${'x' * index}']);
}

const lots = 20000;

void main() async {
  final port = ReceivePort();
  const count = 8;
  for (var i = 0; i < count; i++) {
    await Isolate.spawn(work, [port.sendPort, i, lots]);
  }
  final results = <int, List>{};
  await for (final message in port) {
    final list = message as List;
    results[list[0] as int] = list;
    if (results.length == count) break;
  }
  for (var i = 0; i < count; i++) {
    print(results[i]);
  }
}
''',
  'isolates that start isolates': r'''
import 'dart:async';
import 'dart:isolate';

void level(List<Object> message) {
  final [SendPort port, int depth] = message as List;
  if (depth == 0) {
    port.send('bottom ${Isolate.current.debugName}');
    return;
  }
  Timer(Duration(milliseconds: 1), () {
    Isolate.spawn(level, [port, depth - 1], debugName: 'level ${depth - 1}');
  });
}

void main() async {
  final port = ReceivePort();
  await Isolate.spawn(level, [port.sendPort, 3]);
  print(await port.first);
}
''',
  'the code that the process ends with': r'''
import 'dart:io';
import 'dart:isolate';

void work(SendPort done) {
  exitCode = 42;
  done.send(null);
  // The process ends with the first isolate, though this one waits.
  ReceivePort();
}

void main() async {
  final done = ReceivePort();
  await Isolate.spawn(work, done.sendPort);
  await done.first;
  print('code $exitCode');
}
''',
  'what isolates are given': r'''
import 'dart:isolate';

class Holder {
  final List<int> values;
  Holder(this.values);
}

void main() async {
  final port = ReceivePort();
  final messages = port.asBroadcastStream();
  final holder = Holder([1, 2, 3]);
  final total = 10;
  await Isolate.spawn((SendPort port) {
    holder.values.add(4);
    port.send([holder.values, total, holder.values.length]);
  }, port.sendPort);
  print(await messages.first);
  print(holder.values);

  final unsendable = ReceivePort();
  try {
    await Isolate.spawn(print, unsendable);
  } on ArgumentError catch (error) {
    print((error.message as String).startsWith('Illegal argument'));
  }
  unsendable.close();

  final map = {for (var i = 0; i < 100; i++) 'key $i': i};
  await Isolate.spawn((List message) {
    final [SendPort port, Map<String, int> map] = message as List;
    port.send(map.values.fold<int>(0, (a, b) => a + b));
  }, [port.sendPort, map]);
  print(await messages.first);
  port.close();
}
''',
  'isolates that cannot start': r'''
import 'dart:isolate';

var isMain = false;

class Key {
  int get hashCode => isMain ? 1 : throw 'not here';
  bool operator ==(Object other) => other is Key;
}

void main() async {
  isMain = true;
  final port = ReceivePort();
  final parent = Isolate.current;
  await Isolate.spawn((List message) {
    (message[0] as SendPort).send((message[1] as Isolate).debugName);
  }, [port.sendPort, parent]);
  print(await port.first);
  try {
    await Isolate.spawn((Map map) => print(map.length), {Key(): 1});
  } on IsolateSpawnException catch (error) {
    print(error);
  }
}
''',
  'signals while other isolates wait': r'''
import 'dart:io';
import 'dart:isolate';

void work(SendPort ready) {
  ready.send(null);
  // It waits for good, with all signals blocked.
  ReceivePort();
}

void main() async {
  final ready = ReceivePort();
  await Isolate.spawn(work, ready.sendPort);
  await ready.first;
  final signal = ProcessSignal.sigusr1.watch().first;
  Process.killPid(pid, ProcessSignal.sigusr1);
  print(await signal);
}
''',
  'transferring bytes': r'''
import 'dart:isolate';
import 'dart:typed_data';
void main() async {
  final bytes = Uint8List.fromList([1, 2, 3]);
  final t = TransferableTypedData.fromList([bytes, Int16List.fromList([-1, 256]), ByteData(2)..setUint8(1, 9), Uint8List.fromList([5,6,7,8]).buffer.asUint8List(1, 2)]);
  bytes[0] = 100;
  print(t.runtimeType);
  final b = t.materialize();
  print(b.runtimeType); print(b.lengthInBytes); print(b.asUint8List());
  try { t.materialize(); } catch (e) { print(e); }
  final p = ReceivePort();
  final t2 = TransferableTypedData.fromList([Uint8List(4)..[0] = 1]);
  p.sendPort.send(t2);
  try { t2.materialize(); } catch (e) { print('after send: $e'); }
  try { p.sendPort.send(t2); } catch (e) { print('send again: $e'); }
  final got = await p.first as TransferableTypedData;
  print(got.materialize().asUint8List());
  print(TransferableTypedData.fromList([]).materialize().lengthInBytes);
  final p2 = ReceivePort();
  final t3 = TransferableTypedData.fromList([Uint8List(2)]);
  p2.sendPort.send([t3, t3]);
  final l = await p2.first as List;
  print(identical(l[0], l[1]));
  print(l[0].materialize().lengthInBytes);
  try { l[1].materialize(); } catch (e) { print(e); }
  try { TransferableTypedData.fromList([null as dynamic]); } catch (e) { print(e.runtimeType); }
}
''',
  'transferring bytes commits every alias together': r'''
import 'dart:isolate';
import 'dart:typed_data';

bool refused(void Function() action) {
  try {
    action();
    return false;
  } on ArgumentError {
    return true;
  }
}

Future<void> main() async {
  for (var depth = 0; depth < 3; depth++) {
    for (final invalidFirst in [false, true]) {
      final port = ReceivePort();
      final owner = TransferableTypedData.fromList([Uint8List(1)..[0] = depth]);
      var graph = <Object?>[owner, owner];
      for (var i = 0; i < depth; i++) {
        graph = [graph];
      }
      final invalid = invalidFirst ? [port, graph] : [graph, port];
      if (!refused(() => port.sendPort.send(invalid))) throw StateError('accepted');
      port.sendPort.send(graph);
      if (!refused(owner.materialize)) throw StateError('sender kept bytes');
      var received = await port.first as List;
      for (var i = 0; i < depth; i++) {
        received = received.single as List;
      }
      final first = received.first as TransferableTypedData;
      final last = received.last as TransferableTypedData;
      if (!identical(first, last) || first.materialize().asUint8List().single != depth ||
          !refused(last.materialize)) throw StateError('ownership changed in transit');
    }
  }
  print('ok');
}
''',
  'transferring bytes between isolates': r'''
import 'dart:isolate';
import 'dart:typed_data';

void produce(SendPort port) {
  final chunks = [
    for (var i = 0; i < 4; i++) Uint8List.fromList(List.generate(1000, (j) => i + j)),
  ];
  final bytes = TransferableTypedData.fromList(chunks);
  port.send(bytes);
  try {
    bytes.materialize();
  } on ArgumentError catch (error) {
    port.send(error.message);
  }
}

void main() async {
  final port = ReceivePort();
  final messages = port.asBroadcastStream();
  await Isolate.spawn(produce, port.sendPort);
  final bytes = await messages.first as TransferableTypedData;
  print(await messages.first);
  final list = bytes.materialize().asUint8List();
  print([list.length, list[0], list[999], list[1000], list[3999]]);
  final back = await Isolate.run(() => TransferableTypedData.fromList([Float64List.fromList([0.5, 2])]));
  print(back.materialize().asFloat64List());
  port.close();
}
''',
};

/// Without a package map, only the scheme decides URI resolution. Every other
/// URI component can vary without changing whether the original is returned.
/// The spawn checks cover the product of the four binary options.
const packageUriProgram = r'''
import 'dart:io';
import 'dart:isolate';

Future<void> main() async {
  print((Isolate.packageConfigSync, await Isolate.packageConfig));
  for (final text in ['package:foo/a', 'file:///a', 'https://example.org/a', 'a']) {
    final base = Uri.parse(text);
    for (final path in [base.path, '${base.path}/other']) {
      for (final suffix in [false, true]) {
        final uri = base.replace(path: path, query: suffix ? 'v=1' : null,
            fragment: suffix ? 'section' : null);
        final expected = base.scheme == 'package' ? null : uri;
        if (!identical(Isolate.resolvePackageUriSync(uri), expected) ||
            !identical(await Isolate.resolvePackageUri(uri), expected)) {
          throw StateError('Unexpected package resolution for $uri');
        }
      }
    }
  }
  print('resolved every URI');
  final child = Uri.parse('missing-child.dart');
  final options = [
    for (final env in [null, const <String, String>{}])
      for (final automatic in [false, true])
        for (final root in [null, child])
          for (final config in [null, child]) (env, automatic, root, config),
  ];
  final target = Platform.script.resolveUri(child).toString();
  for (final (env, automatic, root, config) in options) {
    final result = Isolate.spawnUri(child, [], null,
        environment: env, automaticPackageResolution: automatic,
        packageRoot: root, packageConfig: config);
    try {
      await result;
      throw StateError('Unexpected external isolate');
    } on IsolateSpawnException catch (error) {
      print((error.runtimeType, error.message.contains(target)));
    } on UnimplementedError catch (error) {
      print(error);
    } on ArgumentError catch (error) {
      print(error);
    }
  }
}
''';

/// The hash of a copied map key reads its copied Expando.
const expandoHashedKeys = r'''
import 'dart:isolate';

class Hashed {
  final Expando<int> hashes;
  Hashed(this.hashes, int hash) { hashes[this] = hash; }
  @override
  int get hashCode => hashes[this]!;
}

Future<void> main() async {
  final hashes = Expando<int>();
  final index = {for (var i = 0; i < 20; i++) Hashed(hashes, i): i};
  final indexed = await Isolate.run(() => index);
  for (final key in indexed.keys) {
    if (indexed[key] != key.hashCode) throw StateError('copied hash');
  }

  print(indexed.length);
}
''';
