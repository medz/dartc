// Independent loops run on a worker between two effects of a library, whose
// order stays that of the program. Each service tells what it observed.
import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'loops.dart' show pair;

int both(int n) => pair(n, n + 1);

/// The base follows the current directory.
void base(int n) {
  final outer = Uri.base;
  Directory('inner').createSync();
  Directory.current = 'inner';
  final sum = both(n);
  final inner = Uri.base;
  Directory.current = '..';
  print('$sum ${inner == outer.resolve('inner/')} ${Uri.base == outer}');
}

/// The source of a copy is read whole, and a failure keeps what was written.
void bytes(int n) {
  final all = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]);
  final view = Uint8List.sublistView(all, 2)..setRange(0, 4, all);
  print(all);
  final sum = both(n);
  try {
    for (var i = 0; ; i++) {
      view[i] = 10 + i;
    }
  } on RangeError {
    print('$sum $all');
  }
}

/// Reads and writes share the position until the file is closed.
void files(int n) {
  final file = File('text').openSync(mode: .write)..writeStringSync('one');
  final sum = both(n);
  file
    ..writeStringSync('two')
    ..setPositionSync(1);
  final text = String.fromCharCodes(file.readSync(9));
  print('$sum $text ${file.positionSync()}');
  file.closeSync();
  try {
    file.readByteSync();
  } on FileSystemException {
    print('closed');
  }
}

/// Each entry is told once, the failure of another listing in its own turn.
Future<void> listing(int n) async {
  for (final name in ['one', 'two', 'three']) {
    File(name).createSync();
  }
  final entries = <String>[], sums = <int>{};
  await for (final entry in Directory('.').list()) {
    sums.add(both(n));
    entries.add(entry.uri.pathSegments.last);
  }
  try {
    await for (final _ in Directory('none').list()) {
      entries.add('never');
    }
  } on FileSystemException {
    print('$sums ${entries..sort()}');
  }
}

/// The decoder keeps a part of a character, and tells the first wrong byte.
void text(int n) {
  final parts = <String>[];
  final decoder = utf8.decoder.startChunkedConversion(
    ChunkedConversionSink.withCallback(parts.addAll),
  );
  decoder.add([0x61, 0xe2]);
  final sum = both(n);
  decoder
    ..add([0x82])
    ..add([0xac])
    ..close();
  print('$sum ${parts.join()}');
  try {
    utf8.decode([0x61, 0xff, 0x62, 0xfe]);
  } on FormatException catch (error) {
    print(error.offset);
  }
}

/// The reviver sees each value after those within it.
void json(int n) {
  final keys = <Object?>[];
  final value = jsonDecode(
    '[1, {"a": 2}]',
    reviver: (key, value) {
      keys.add(key);
      return key == 'a' ? both(n) : value;
    },
  );
  print('$keys $value');
  try {
    jsonDecode('[1, x, y]');
  } on FormatException catch (error) {
    print(error.offset);
  }
}

/// What the program still reaches is not cleared.
void weak(int n) {
  final object = Object(), names = Expando<String>()..[object] = 'kept';
  final reference = WeakReference(object);
  final sum = both(n);
  final target = reference.target;
  print('$sum ${identical(target, object)} ${names[target!]}');
}

/// The child has no reader for its output, and still gets on with the rest.
/// Its echo is a program, since a shell may keep what its own could not write.
Future<void> processes(int n) async {
  const script =
      r'trap "" PIPE; read line; /bin/echo lost 2>/dev/null; '
      r'echo "$line" >&2';
  final process = await Process.start('sh', ['-c', script]);
  await process.stdout.listen(null).cancel();
  process.stdin.writeln('sent');
  final sum = both(n);
  await process.stdin.close();
  final errors = await process.stderr.transform(utf8.decoder).join();
  print('$sum ${errors.trim()} ${await process.exitCode}');
}

/// The bytes arrive in the order of the writes, and then the end.
Future<void> sockets(int n) async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final client = await Socket.connect(server.address, server.port);
  final peer = await server.first;
  client.write('one');
  await client.flush();
  final sum = both(n);
  client.write('two');
  await client.close();
  print('$sum ${await utf8.decodeStream(peer)}');
  peer.destroy();
  await client.drain<void>();
}

/// A session begins, and a peer without TLS ends it.
Future<void> secure(int n) async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final client = SecureSocket.connect(server.address, server.port);
  final peer = await server.first;
  final sum = both(n);
  peer.write('No record of TLS starts like this.');
  try {
    (await client).destroy();
  } on TlsException {
    print('$sum refused');
  }
  peer.destroy();
}

/// A full buffer takes a part of the bytes, and the rest follows it.
Future<void> partial(int n) async {
  final server = await RawServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final client = await RawSocket.connect(server.address, server.port);
  final peer = await server.first;
  final part = Uint8List(1 << 20);
  for (var i = 0; i < part.length; i++) {
    part[i] = i % 251;
  }
  var at = part.length, count = 0;
  for (; at == part.length; count += part.length) {
    at = client.write(part);
  }
  final sum = both(n);
  client.listen((event) {
    if (event != .write || at == part.length) return;
    at += client.write(part, at);
    client.writeEventsEnabled = at < part.length;
    if (at == part.length) client.shutdown(.send);
  });
  var received = 0, inOrder = true;
  await for (final event in peer) {
    if (event == .readClosed) break;
    if (event != .read) continue;
    for (final byte in peer.read() ?? const <int>[]) {
      inOrder &= byte == received++ % part.length % 251;
    }
  }
  await client.close();
  print('$sum ${received == count} $inOrder');
}

/// Nothing arrives once a subscription is over, though another gets it.
Future<void> changes(int n) async {
  final directory = Directory('watched')..createSync();
  var count = 0;
  final canceled = directory.watch().listen((_) => count++);
  final other = directory.watch(events: FileSystemEvent.create).first;
  File('watched/new').createSync();
  final sum = both(n);
  await canceled.cancel();
  final event = await other;
  print('$sum ${event.path} $count');
}

/// The parts of a stream are one, and its checksum tells of the last byte.
void compression(int n) {
  final parts = <List<int>>[];
  final encoder = gzip.encoder.startChunkedConversion(
    ChunkedConversionSink.withCallback(parts.addAll),
  );
  encoder.add(ascii.encode('one'));
  final sum = both(n);
  encoder
    ..add(ascii.encode('two'))
    ..close();
  final packed = [for (final part in parts) ...part];
  print('$sum ${ascii.decode(gzip.decode(packed))}');
  // The checksum is before the four bytes of the length.
  packed[packed.length - 5] ^= 1;
  try {
    gzip.decode(packed);
  } on FormatException {
    print('damaged');
  }
}

/// Each function runs once, also the one that throws.
void tracing(int n) {
  final calls = <String>[];
  final sum = Timeline.timeSync('sum', () {
    calls.add('sum');
    return both(n);
  });
  try {
    Timeline.timeSync('error', () {
      calls.add('error');
      throw sum;
    });
  } on int catch (error) {
    print('$error $calls');
  }
}

/// The first lookup reads the configuration, which then stays as it was.
Future<void> packages(int n) async {
  final config = File('packages.json')
    ..writeAsStringSync(
      '{"packages": [{"name": "a", "rootUri": "a", "packageUri": "lib/"}]}',
    );
  final uri = Uri.parse('package:a/b.dart');
  final found = Isolate.resolvePackageUriSync(uri);
  final sum = both(n);
  config.deleteSync();
  final later = await Isolate.resolvePackageUri(uri);
  print('$sum ${found == Uri.base.resolve('a/lib/b.dart')} ${later == found}');
}

/// The work before a throw is done, and that after it never starts. The error
/// keeps the trace of its first throw.
void throws(int n) {
  final effects = <String>[], error = StateError('late');
  int fail(String name) {
    effects.add(name);
    throw error;
  }

  StackTrace? first;
  try {
    print(both(n) + fail('first') + fail('never'));
  } on StateError catch (_, trace) {
    first = trace;
  }
  try {
    effects.add('${both(n)}');
    fail('second');
  } on StateError catch (_, trace) {
    print('$effects ${identical(first, trace)} ${error.stackTrace == first}');
  }
}

const services = <String, FutureOr<void> Function(int)>{
  'base': base,
  'bytes': bytes,
  'files': files,
  'listing': listing,
  'text': text,
  'json': json,
  'weak': weak,
  'processes': processes,
  'sockets': sockets,
  'secure': secure,
  'partial': partial,
  'changes': changes,
  'compression': compression,
  'tracing': tracing,
  'packages': packages,
  'throws': throws,
};

Future<void> main(List<String> args) async {
  final home = Directory.systemTemp.createTempSync('services-');
  Directory.current = home;
  await services[args.first]!(int.parse(args.last));
  // Windows keeps the directory that a program is in.
  Directory.current = home.parent;
  home.deleteSync(recursive: true);
}
