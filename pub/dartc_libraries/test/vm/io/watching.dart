import 'dart:async';
import 'dart:io';

/// What `FileSystemEntity.watch` declares. The system may put events together
/// and tell of earlier ones, so each step waits for what it must bring.
Future<void> main() async {
  // Unless all is done.
  exitCode = 1;
  final root = Directory.systemTemp.createTempSync('watching');
  final path = root.path;
  await children(Directory('$path/children')..createSync());
  await kinds(Directory('$path/kinds')..createSync());
  await one(File('$path/one')..createSync());
  await tree(Directory('$path/tree')..createSync());
  await endings(Directory('$path/endings')..createSync());
  await pending(Directory('$path/pending')..createSync());
  await descriptors(Directory('$path/descriptors')..createSync());
  root.deleteSync(recursive: true);
  exitCode = 0;
}

final slash = Platform.pathSeparator;

extension on StreamIterator<FileSystemEvent> {
  /// The next event that [test] accepts.
  Future<FileSystemEvent> until(bool Function(FileSystemEvent) test) async {
    while (await moveNext()) {
      if (test(current)) return current;
    }
    throw StateError('No such event');
  }
}

Future<void> children(Directory directory) async {
  final events = StreamIterator(directory.watch());
  final first = events.until((event) => event is FileSystemCreateEvent);
  final path = '${directory.path}${slash}a';
  final file = File(path)..createSync();
  final created = await first;
  assert(created.path == path && !created.isDirectory);
  assert(created.type == FileSystemEvent.create);

  file.writeAsStringSync('text');
  final written = await events.until((event) => event is FileSystemModifyEvent);
  assert(written.path == path);

  file.renameSync('${directory.path}${slash}b');
  final moved = await events.until((event) => event is FileSystemMoveEvent);
  assert(moved.path == path);
  assert(
    (moved as FileSystemMoveEvent).destination == '${directory.path}${slash}b',
  );

  File('${directory.path}${slash}b').deleteSync();
  final gone = await events.until((event) => event is FileSystemDeleteEvent);
  assert(gone.path == '${directory.path}${slash}b');

  Directory('${directory.path}${slash}c').createSync();
  final inner = await events.until((event) => event is FileSystemCreateEvent);
  assert(inner.path == '${directory.path}${slash}c' && inner.isDirectory);
  await events.cancel();
}

/// Only the events that were asked for arrive, and to all who listen.
Future<void> kinds(Directory directory) async {
  final stream = directory.watch(events: FileSystemEvent.delete);
  assert(stream.isBroadcast);
  final both = [for (var i = 0; i < 2; i++) stream.first];
  File('${directory.path}${slash}a')
    ..writeAsStringSync('text')
    ..deleteSync();
  for (final event in await Future.wait(both)) {
    assert(event is FileSystemDeleteEvent && event.path.endsWith('${slash}a'));
  }
}

Future<void> one(File file) async {
  // As declared.
  if (Platform.isWindows) {
    try {
      await file.watch().first;
      assert(false, 'No error');
    } on FileSystemException catch (error) {
      assert(error.path == file.path);
    }
    return;
  }
  final events = file.watch().toList();
  file.writeAsStringSync('text');
  await Future<void>.delayed(const Duration(milliseconds: 200));
  file.deleteSync();
  final all = await events;
  assert(all.every((event) => event.path == file.path));
  assert(all.any((event) => event is FileSystemModifyEvent));
  assert(all.last is FileSystemDeleteEvent);
}

Future<void> tree(Directory directory) async {
  final inner = Directory('${directory.path}${slash}a${slash}b')
    ..createSync(recursive: true);
  if (Platform.isLinux) {
    try {
      directory.watch(recursive: true);
      assert(false, 'No error');
    } on UnsupportedError {
      // As declared.
    }
    return;
  }
  final flat = <FileSystemEvent>[];
  final subscription = directory.watch().listen(flat.add);
  final events = StreamIterator(directory.watch(recursive: true));
  final path = '${inner.path}${slash}c';
  final created = events.until((event) => event.path == path);
  File(path).createSync();
  assert(await created is FileSystemCreateEvent);
  assert(flat.every((event) => event.path != path));
  await events.cancel();
  await subscription.cancel();
}

Future<void> endings(Directory directory) async {
  final inner = Directory('${directory.path}${slash}a')..createSync();
  final events = inner.watch().toList();
  inner.deleteSync();
  final last = (await events).last;
  assert(last is FileSystemDeleteEvent && last.path == inner.path);
  try {
    await inner.watch().first;
    assert(false, 'No error');
  } on PathNotFoundException catch (error) {
    assert(error.path == inner.path);
  }
}

/// A subscription that is over gets nothing, not even what already happened.
Future<void> pending(Directory directory) async {
  final seen = <FileSystemEvent>[];
  final subscription = directory.watch().listen(seen.add);
  final events = StreamIterator(directory.watch());
  final created = events.until((event) => event is FileSystemCreateEvent);
  File('${directory.path}${slash}a').createSync();
  await subscription.cancel();
  assert((await created).path == '${directory.path}${slash}a');
  assert(seen.isEmpty);
  await events.cancel();
}

/// A watch that nobody listens to holds nothing, and can start again.
Future<void> descriptors(Directory directory) async {
  // Windows has no such directory.
  int count() =>
      Platform.isWindows ? 0 : Directory('/dev/fd').listSync().length;
  Future<void> watch() async {
    final events = StreamIterator(directory.watch());
    final next = events.until((event) => event is FileSystemCreateEvent);
    directory.createTempSync();
    await next;
    await events.cancel();
  }

  await watch();
  final before = count();
  for (var i = 0; i < 5; i++) {
    await watch();
  }
  assert(count() == before);
}
