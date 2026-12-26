/// What `SendPort.send` does with each kind of object: it copies all that can
/// change and keeps the shape of the graph.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:developer' show UserTag;
import 'dart:ffi' show DynamicLibrary, Finalizable;
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

final class const Tagged(final Object value);

final class Node(final String name) {
  Node? next;
}

enum Color() {
  red,
  green,
}

@pragma('vm:isolate-unsendable')
class Marked();
final class Below() extends Marked;
final class Owner() implements Finalizable;

/// The copy of [value] that a port receives.
Future<T> sent<T>(T value) async {
  final port = ReceivePort();
  port.sendPort.send(value);
  return await port.first as T;
}

void refuses(Object? value) {
  final port = RawReceivePort((_) => throw StateError('It was sent.'));
  try {
    port.sendPort.send([1, value]);
  } on ArgumentError {
    return port.close();
  }
  throw StateError('$value was sent.');
}

void check(bool holds, String claim) {
  if (!holds) throw StateError(claim);
}

Future<void> scalars() async {
  for (final value in [
    null,
    true,
    0,
    -1,
    1 << 62,
    1.5,
    '',
    'text',
    '\u{1f600}',
  ]) {
    check(await sent<Object?>(value) == value, '$value is equal');
  }
  check((await sent(double.nan)).isNaN, 'NaN');
  check(identical(await sent(Color.green), Color.green), 'a value of an enum');
  check(identical(await sent(const [1]), const [1]), 'a constant');
  const made = [
    Tagged({1, 2}),
    Tagged({
      'a': [1.5],
    }),
  ];
  final [first, second] = await sent([made.last, made]) as List;
  check(identical(first, made.last), 'a constant map');
  check(identical(second, made), 'a list of constants');
  check(!identical(await sent(Tagged({1})), const Tagged({1})), 'no constant');
  final Object sentThere = const Tagged({3});
  check(
    await Isolate.run(() => identical(sentThere, const Tagged({3}))),
    'a constant that the receiver makes',
  );
  check(identical(await sent(print), print), 'a function without a state');
}

/// Records keep their fields and types, whatever types they had here.
Future<void> records() async {
  const name = 'name';
  final (Object, Object) wide = (name, 2);
  final node = Node(name);
  final list = [(name, 1), (name, 2)];
  final values = await sent<List<Object?>>([
    (name, 1),
    (name, 1.5),
    wide,
    const (name, 3),
    (node, node),
    list,
    (1, 2, z: (name, null)),
  ]);
  check(values[0] == (name, 1) && values[0] is (String, int), 'an int');
  check(values[1] == (name, 1.5) && values[1] is (String, double), 'a double');
  check(values[2] == wide && values[2] is (String, int), 'wide types');
  check(values[3] == (name, 3), 'a constant record');
  final (Node a, Node b) = values[4] as (Node, Node);
  check(identical(a, b) && !identical(a, node), 'an object in two fields');
  final pairs = values[5] as List<(String, int)>..add((name, 4));
  check(pairs[1].$2 + pairs[2].$2 == 6 && list.length == 2, 'a list');
  check(values[6] == (1, 2, z: (name, null)), 'a record in a record');
}

Future<void> graphs() async {
  final first = Node('first'), second = Node('second')..next = first;
  first.next = second;
  final [a, b, c] = await sent([first, second, first]);
  check(identical(a, c) && identical(a.next, b), 'shared objects are shared');
  check(identical(b.next, a) && !identical(a, first), 'a cycle is copied');
  check(a.name == 'first', 'fields');
  Node? chain;
  for (var i = 0; i < 100000; i++) {
    chain = Node('$i')..next = chain;
  }
  var count = 0;
  for (var at = await sent(chain); at != null; at = at.next) {
    count++;
  }
  check(count == 100000, 'a long chain');
}

/// A copy of a timer does not run, and leads to no other timer.
Future<void> timers() async {
  final port = ReceivePort();
  final before = Timer(const Duration(hours: 1), port.close);
  final timer = Timer(const Duration(hours: 1), () {});
  final after = Timer(const Duration(hours: 1), port.close);
  final copy = await sent(timer);
  check(!copy.isActive && timer.isActive, 'a timer stays with its isolate');
  copy.cancel();
  check(before.isActive && after.isActive, 'its copy cancels no other');
  for (final timer in [before, timer, after]) {
    timer.cancel();
  }
  port.close();
}

Future<void> collections() async {
  final key = Node('key');
  final (map, set, own) = await sent((
    {key: 1, 'text': 2, 3: key},
    {key, 4.0}..remove(4.0),
    HashSet<Node>.identity()..add(key),
  ));
  final copy = map[3] as Node;
  check(map[copy] == 1 && map['text'] == 2, 'keys without equality');
  check(set.contains(copy) && set.length == 1, 'a set');
  check(own.contains(copy) && !own.contains(key), 'a set by identity');
  check(map.keys.first == copy, 'the order');
  final (names, weak) = await sent((
    Expando<String>()..[key] = 'name',
    [WeakReference(key), key],
  ));
  final other = weak.last as Node;
  check(names[other] == 'name', 'what is attached to an object');
  check(
    identical((weak.first as WeakReference<Node>).target, other),
    'a weak reference',
  );
}

Future<void> bytes() async {
  final list = Uint8List.fromList([1, 2, 3, 4]);
  final (whole, part, data) = await sent((
    list,
    Uint8List.sublistView(list, 1, 3),
    ByteData.sublistView(list, 2),
  ));
  whole[2] = 9;
  check('$part ${data.getUint8(0)}' == '[2, 9] 9', 'views share their bytes');
  check(list[2] == 3, 'the bytes are copied');
  check(
    '${part.offsetInBytes} ${part.buffer.asUint8List()}' == '1 [1, 2, 9, 4]',
    'the buffer of a view',
  );
  final large = await sent(Float64List(100000)..[99999] = 0.5);
  check(large.length == 100000 && large.last == 0.5, 'large lists');

  // So many copies go to the other isolate as they are. Those for nobody are
  // freed, as well as those that ended with an object that cannot be sent.
  final many = [for (var i = 0; i < 100000; i++) '$i'];
  final all = Uint8List(1 << 24)..fillRange(0, 1 << 24, 1);
  final (texts, copy) = await sent((many, all));
  check(texts.last == '99999' && texts.length == 100000, 'many objects');
  check(copy.length == 1 << 24 && copy.last == 1, 'many bytes');
  final closed = ReceivePort()..close();
  for (var i = 0; i < 64; i++) {
    closed.sendPort.send(all);
    refuses((all, closed));
    await sent(i);
  }
  check(ProcessInfo.maxRss < 1 << 29, 'copies that nobody has');
}

Future<void> closures() async {
  var count = 0;
  int next() => ++count;
  final other = await sent(next);
  check(other() == 1 && other() == 2 && next() == 1, 'captured variables');
}

Future<void> ports() async {
  final port = ReceivePort(), capability = Capability();
  check(await sent(port.sendPort) == port.sendPort, 'ports are equal');
  check((await sent(port.sendPort)).hashCode == port.sendPort.hashCode, 'hash');
  check(await sent(capability) == capability, 'capabilities are equal');
  check(Capability() != capability, 'each capability is another');
  final list = [1];
  port.sendPort.send(list);
  list.add(2);
  port.sendPort.send('last');
  final received = <Object?>[];
  await for (final message in port) {
    received.add(message);
    if (message == 'last') port.close();
  }
  check('$received' == '[[1], last]', 'copies in the order of sending');
  port.sendPort.send('lost');
  port.sendPort.send(Uint8List(100000));
}

/// Keeps the graph that it gets, tells what that is, changes it and ends.
void keep(SendPort answers) {
  final port = RawReceivePort();
  late final List<List<int>> kept;
  port.handler = (Object? message) {
    if (message is List<List<int>>) {
      kept = message;
      return;
    }
    final before = '$kept';
    kept.first.add(9);
    answers.send((before, '$kept'));
    port.close();
  };
  answers.send(port.sendPort);
}

/// Neither isolate sees what the other does to the lists after the sending.
Future<void> isolation() async {
  final answers = ReceivePort();
  await Isolate.spawn(keep, answers.sendPort);
  final messages = StreamIterator<Object?>(answers);
  await messages.moveNext();
  final other = messages.current! as SendPort;
  final shared = [1], graph = [shared, shared];
  other.send(graph);
  shared.add(2);
  other.send('answer');
  await messages.moveNext();
  // The one list of the graph is one list there too.
  check(messages.current == ('[[1], [1]]', '[[1, 9], [1, 9]]'), 'the receiver');
  check('$graph' == '[[1, 2], [1, 2]]', 'the sender');
  // Its port is closed, which nobody is told.
  other.send(graph);
  answers.close();
}

Future<void> transfers() async {
  final bytes = TransferableTypedData.fromList([
    Uint8List.fromList([1, 2]),
    Uint16List.fromList([3]),
  ]);
  final moved = await sent(bytes);
  void isSpent(TransferableTypedData data) {
    try {
      data.materialize();
    } on ArgumentError {
      return;
    }
    throw StateError('The bytes were there twice.');
  }

  isSpent(bytes);
  final buffer = moved.materialize();
  isSpent(moved);
  // The bytes are those of the buffer now, which can be sent like any other.
  final view = buffer.asUint8List()..[3] = 4;
  check('${await sent(view)}' == '[1, 2, 3, 4]', 'bytes');
  // A view keeps what lies ahead of it, though no object holds these bytes.
  for (final part in [
    Uint16List.sublistView(view, 2),
    Uint8List.sublistView(view, 4),
  ]) {
    final copy = await sent(part);
    check('$copy' == '$part', 'the elements of a view');
    check(copy.offsetInBytes == part.offsetInBytes, 'where a view begins');
    check('${copy.buffer.asUint8List()}' == '$view', 'all bytes of a view');
  }
  refuses(moved);

  // The bytes die with the object that has them, and with a message that
  // nobody receives.
  final megabytes = Uint8List(16 << 20)..fillRange(0, 16 << 20, 1);
  final closed = ReceivePort()..close();
  for (var i = 0; i < 64; i++) {
    TransferableTypedData.fromList([megabytes]);
    closed.sendPort.send(TransferableTypedData.fromList([megabytes]));
    final given = await sent(TransferableTypedData.fromList([megabytes]));
    given.materialize();
  }
  check('$view' == '[1, 2, 3, 4]', 'the bytes of a buffer died before it');
  check(ProcessInfo.maxRss < 1 << 30, 'transferred bytes that nobody has');
}

Future<void> rawPorts() async {
  final zone = Completer<Zone>();
  runZoned(() {
    late final RawReceivePort port;
    port = RawReceivePort((Object? _) {
      port.close();
      zone.complete(Zone.current);
    });
    port.sendPort.send(null);
  });
  check(identical(await zone.future, Zone.root), 'the root zone');
  // A handler can take less than any message.
  final text = Completer<String>(), narrow = RawReceivePort();
  narrow.handler = (String message) {
    narrow.close();
    text.complete(message);
  };
  narrow.sendPort.send('text');
  check(await text.future == 'text', 'a handler of strings');
  // A port that never came to be does not keep the program either.
  for (final take in [
    () => narrow.handler = () {},
    () => RawReceivePort(() {}),
  ]) {
    try {
      take();
    } on ArgumentError catch (error) {
      check(error.name == 'handler', 'the name of a wrong handler');
      continue;
    }
    throw StateError('A handler without a parameter was taken.');
  }
  // An open port does not keep the program if it says so.
  RawReceivePort().keepIsolateAlive = false;
}

/// Sends numbers of three words each, some with what fills much of a chunk.
void sendMany((SendPort, int) to) {
  final (port, sender) = to;
  for (var i = 0; i < 20000; i++) {
    port.send((sender, i, i % 97 == 0 ? Uint8List(9000) : null));
  }
}

/// Several isolates send at once, more than the spare chunks hold.
Future<void> crowds() async {
  final port = ReceivePort(), next = List.filled(4, 0);
  for (var sender = 0; sender < next.length; sender++) {
    await Isolate.spawn(sendMany, (port.sendPort, sender));
  }
  await for (final (int sender, int i, Uint8List? _) in port) {
    if (next[sender]++ != i) throw StateError('$sender sent $i too early');
    if (next.every((n) => n == 20000)) port.close();
  }
}

/// A chain of so many nodes, of which each has a name of its own.
Node chain(int length) {
  Node? first;
  for (var i = 0; i < length; i++) {
    first = Node('$i')..next = first;
  }
  return first!;
}

/// A message holds nothing of a longer or shorter one before it.
Future<void> sizes() async {
  for (final length in [3, 5000, 2, 700, 60000, 20, 5000, 1]) {
    var node = await sent<Node?>(chain(length));
    for (var i = length - 1; i >= 0; i--) {
      if (node!.name != '$i') throw StateError('${node.name} is not $i');
      node = node.next;
    }
    check(node == null, 'the end of a chain of $length');
  }
  // One that cannot be sent leaves the next as it is.
  refuses([chain(900), Marked()]);
  check((await sent(chain(9))).name == '8', 'a chain after a refusal');
}

/// A copy of the object for an isolate still controls it.
Future<void> controllers() async {
  final copy = await sent(Isolate.current);
  final port = ReceivePort();
  copy.ping(port.sendPort, response: 1);
  check(await port.first == 1, 'a copy of an isolate');
  check(
    copy.pauseCapability == Isolate.current.pauseCapability,
    'the capability of a copy',
  );
}

Future<void> main() async {
  await controllers();
  await scalars();
  await records();
  await graphs();
  await timers();
  await collections();
  await bytes();
  await closures();
  await ports();
  await isolation();
  await transfers();
  await rawPorts();
  await crowds();
  await sizes();
  refuses(ReceivePort()..close());
  refuses(RawReceivePort()..close());
  refuses(Finalizer<int>((_) {}));
  refuses(DynamicLibrary.process());
  refuses(UserTag('tag'));
  refuses(Marked());
  refuses(Below());
  refuses(Owner());
}
