import 'dart:async';
import 'dart:convert';

import 'package:dartc_libraries/io/io.dart';

/// The documentation of dart:io gives the methods that return a future so that
/// the program goes on while the system works. A pipe with a name lets its
/// readers and writers wait for each other.
Future<void> main() async {
  // Unless all is done.
  exitCode = 1;
  final home = Directory.systemTemp.createTempSync('pipes_');
  try {
    final pipes = [for (final name in 'ab'.split('')) '${home.path}/$name'];
    assert(Process.runSync('mkfifo', pipes).exitCode == 0);
    final [pipe, other] = [for (final path in pipes) File(path)];
    await whole(pipe);
    await copies(home, pipe, other);
    await openFiles(pipe);
    await signals(pipe);
    await full(pipe);
    await gone(pipe);
  } finally {
    home.deleteSync(recursive: true);
  }
  exitCode = 0;
}

// More than a pipe holds.
final long = 'long ' * 99999;

Future<void> whole(File pipe) async {
  for (var i = 0; i < 100; i++) {
    final written = pipe.writeAsString('text $i');
    assert(await pipe.readAsString() == 'text $i');
    await written;
  }
  for (final text in ['', 'text', long]) {
    final read = pipe.readAsString();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await pipe.writeAsString(text, mode: FileMode.append);
    assert(await read == text);
  }
  final closed = (pipe.openWrite()..write(long)).close();
  assert(await utf8.decodeStream(pipe.openRead()) == long);
  await closed;
}

Future<void> copies(Directory home, File pipe, File other) async {
  final file = File('${home.path}/file')..writeAsStringSync('old ' * 999999);
  final written = pipe.writeAsString(long);
  await pipe.copy(file.path);
  await written;
  assert(file.readAsStringSync() == long);

  final copied = file.copy(pipe.path);
  final passed = pipe.copy(other.path);
  assert(await other.readAsString() == long);
  await copied;
  await passed;
  file.deleteSync();
}

/// Files that are open, whether or not that waited for the other end.
Future<void> openFiles(File pipe) async {
  final reader = await pipe.open();
  final first = reader.read(9);
  final writer = pipe.openSync(mode: FileMode.writeOnly)
    ..writeStringSync('text');
  assert(utf8.decode(await first) == 'text');
  final second = reader.readByte();
  await writer.writeString('more');
  assert(await second == 'm'.codeUnitAt(0));
  assert(utf8.decode(reader.readSync(9)) == 'ore');

  // Nobody else can use one while it waits.
  final third = reader.read(9);
  await Future<void>.delayed(const Duration(milliseconds: 20));
  try {
    reader.readSync(1);
    assert(false);
  } on FileSystemException {
    // As it should be.
  }
  final many = writer.writeString(long);
  var length = (await third).length;
  while (length < long.length) {
    length += (await reader.read(1 << 20)).length;
  }
  await many;
  assert(reader.readSync(0).isEmpty);

  // Not what they are open for.
  for (final operation in [
    () => reader.writeString('x'),
    () => writer.read(1),
    () => writer.writeString('é', encoding: ascii),
  ]) {
    final outcome = operation();
    assert(await outcome.then((_) => false, onError: (_) => true));
  }
  final other = await pipe.open(mode: FileMode.writeOnly);
  for (final operation in [
    () => reader.writeStringSync('x'),
    () => other.readByteSync(),
  ]) {
    try {
      operation();
      assert(false);
    } on FileSystemException {
      // As it should be.
    }
  }
  await other.close();
  await writer.close();
  assert((await reader.read(9)).isEmpty);
  // After the end, macOS waits for the next writer.
  if (!Platform.isMacOS) assert(await reader.readByte() == -1);
  await reader.close();
}

/// A signal that the program listens to does not end the wait for a writer.
Future<void> signals(File pipe) async {
  final listener = ProcessSignal.sigusr1.watch().listen((_) {});
  final reader = await pipe.open();
  final writer = await Process.start('sh', [
    '-c',
    r'sleep 0.1; kill -USR1 $0; sleep 0.1; printf A > "$1"',
    '$pid',
    pipe.path,
  ]);
  assert(reader.readByteSync() == 'A'.codeUnitAt(0));
  assert(await writer.exitCode == 0);
  await reader.close();
  await listener.cancel();
}

/// Other events come while a pipe has no room.
Future<void> full(File pipe) async {
  final sink = pipe.openWrite()..write(long);
  final written = pipe.writeAsString(long);
  final reader = await pipe.open();
  var ticks = 0;
  final timer = Timer.periodic(const Duration(milliseconds: 1), (_) => ticks++);
  await Future<void>.delayed(const Duration(milliseconds: 50));
  timer.cancel();
  assert(ticks > 5);
  final closed = sink.close();
  var length = 0;
  while (length < 2 * long.length) {
    length += (await reader.read(1 << 20)).length;
  }
  await closed;
  await written;
  await reader.close();
}

/// A reader that leaves is an error of the writer.
Future<void> gone(File pipe) async {
  Future<bool> fails(Future<void> Function() write) async {
    final reader = pipe.open();
    final written = write().then(
      (_) => false,
      onError: (Object error) => error is FileSystemException,
    );
    await (await reader).read(1);
    await (await reader).close();
    return written;
  }

  assert(await fails(() => pipe.writeAsString(long)));
  assert(
    await fails(() async {
      final sink = pipe.openWrite()..write(long);
      sink.done.ignore();
      await sink.close();
    }),
  );
}
