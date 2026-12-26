import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// What the documentation comments of dart:io say about files.
Future<void> main() async {
  final home = Directory.systemTemp.createTempSync('files_');
  try {
    contents(home);
    await untold();
    await streams(home);
    await positions(home);
    await flushes(home);
    renaming(home);
    copies(home);
    await pieces(home);
    await zones(home);
    await failures(home);
    await overrides(home);
    await pipes();
    await locks(home);
  } finally {
    home.deleteSync(recursive: true);
  }
}

bool throws<T>(void Function() body) {
  try {
    body();
  } on Object catch (error) {
    if (error is! T) throw StateError('$error is no $T');
    return true;
  }
  return false;
}

Future<bool> fails<T>(Future<Object?> Function() body) async {
  try {
    await body();
  } on Object catch (error) {
    return error is T;
  }
  return false;
}

void contents(Directory home) {
  final file = File('${home.path}/a');
  assert(!file.existsSync());
  file.writeAsStringSync('één\ntwo\r\nthree');
  assert(file.existsSync() && file.lengthSync() == 16);
  assert(file.readAsStringSync() == 'één\ntwo\r\nthree');
  assert(file.readAsLinesSync().join('|') == 'één|two|three');
  file.writeAsBytesSync([256 + 65, -1], mode: FileMode.append);
  assert(file.readAsBytesSync().skip(16).join(',') == '65,255');
  file.writeAsStringSync('');
  assert(file.readAsBytesSync().isEmpty);
  assert(file.readAsLinesSync().isEmpty);

  // Larger than any block that is read at once.
  final large = List.generate(300000, (i) => i * 7 & 0xff);
  file.writeAsBytesSync(large);
  final read = file.readAsBytesSync();
  assert(read.length == large.length);
  for (var i = 0; i < large.length; i++) {
    assert(read[i] == large[i]);
  }

  final time = DateTime.fromMillisecondsSinceEpoch(1234567890123);
  file
    ..setLastModifiedSync(time)
    ..setLastAccessedSync(DateTime.fromMillisecondsSinceEpoch(-1500));
  assert(file.lastModifiedSync() == time);
  assert(file.lastAccessedSync().millisecondsSinceEpoch == -1500);
}

/// Linux tells that some files are empty, and gives a number in one piece.
Future<void> untold() async {
  final file = File('/proc/sys/kernel/pid_max');
  if (!Platform.isLinux || !file.existsSync()) return;
  final text = utf8.decode(await file.openRead().expand((e) => e).toList());
  assert(text.length > 2 && int.parse(text) > 9);
  assert(file.readAsStringSync() == text);
  assert(await file.readAsString() == text);
  assert(file.readAsBytesSync().length == text.length);
  assert((await file.readAsLines()).single == text.trimRight());
}

Future<void> streams(Directory home) async {
  final file = File('${home.path}/stream');
  final sink = file.openWrite()
    ..write('ab')
    ..writeAll([1, 2], '-')
    ..writeln()
    ..writeCharCode(0x20ac)
    ..add([256 + 10]);
  await sink.addStream(Stream.fromIterable([utf8.encode('last')]));
  await sink.flush();
  assert(file.readAsStringSync() == 'ab1-2\n€\nlast');
  await sink.close();
  await sink.done;
  assert(throws<StateError>(() => sink.write('more')));

  final appended = file.openWrite(mode: FileMode.append)..write('+');
  await appended.close();
  assert(await file.openRead(6).transform(utf8.decoder).join() == '€\nlast+');
  assert(await file.openRead(1, 3).transform(utf8.decoder).join() == 'b1');
  assert(await file.openRead(2, 2).isEmpty);

  // Errors come through the stream and through every future of the sink.
  final missing = File('${home.path}/no/file');
  assert(await fails<FileSystemException>(() => missing.openRead().toList()));
  final failing = missing.openWrite()..write('x');
  failing.done.ignore();
  assert(await fails<FileSystemException>(failing.flush));
  assert(await fails<FileSystemException>(failing.close));
  assert(await fails<FileSystemException>(() => failing.done));

  // A stream that is cancelled frees the file.
  await for (final part in file.openRead()) {
    assert(part.isNotEmpty);
    break;
  }

  // Linux cannot wait for a device, which is always ready.
  final zeros = await File('/dev/zero').openRead(0, 200000).toList();
  assert(zeros.fold(0, (sum, part) => sum + part.length) == 200000);
}

Future<void> positions(Directory home) async {
  final path = '${home.path}/random';
  final file = File(path).openSync(mode: FileMode.write);
  file.writeStringSync('0123456789');
  assert(file.positionSync() == 10 && file.lengthSync() == 10);
  file.setPositionSync(3);
  assert(file.readByteSync() == 0x33 && file.positionSync() == 4);
  final buffer = List.filled(5, 0);
  assert(file.readIntoSync(buffer, 1, 4) == 3);
  assert(buffer.join(',') == '0,52,53,54,0');
  assert(utf8.decode(file.readSync(100)) == '789');
  assert(file.readByteSync() == -1 && file.readSync(1).isEmpty);
  file
    ..truncateSync(4)
    ..setPositionSync(4);
  assert(file.writeByteSync(0x41) == 1);
  file
    ..writeFromSync([0, 0x42, 0], 1, 2)
    ..flushSync();
  assert(File(path).readAsStringSync() == '0123AB');

  // One operation at a time.
  final pending = file.setPosition(1);
  assert(throws<FileSystemException>(file.positionSync));
  await pending;
  assert(await file.readByte() == 0x31);
  assert((await file.read(2)).length == 2);
  await file.close();
  assert(await fails<FileSystemException>(file.length));

  final appended = await File(path).open(mode: FileMode.append);
  assert(await appended.position() == 6);
  await appended.writeString('!');
  await appended.close();
  assert(await File(path).readAsString() == '0123AB!');
}

/// A long file reaches the device in parts, a short one at once.
Future<void> flushes(Directory home) async {
  final path = '${home.path}/flushed';
  for (final length in const [0, 1, 9000001]) {
    final bytes = Uint8List(length)..fillRange(0, length, 7);
    final file = await File(path).writeAsBytes(bytes, flush: true);
    assert(file.lengthSync() == length);
    final open = await file.open(mode: FileMode.append);
    await open.writeFrom(bytes);
    final pending = open.flush();
    assert(throws<FileSystemException>(open.positionSync));
    assert(identical(await pending, open));
    assert(await open.position() == 2 * length);
    await open.close();
    assert(await fails<FileSystemException>(open.flush));
    assert(file.readAsBytesSync().every((byte) => byte == 7));
  }
}

void renaming(Directory home) {
  final a = File('${home.path}/r1')..writeAsStringSync('1');
  final b = File('${home.path}/r2')..writeAsStringSync('2');
  final renamed = a.renameSync(b.path);
  assert(renamed.path == b.path && !a.existsSync());
  assert(b.readAsStringSync() == '1');
  final directory = Directory('${home.path}/rd')..createSync();
  assert(throws<FileSystemException>(() => b.renameSync(directory.path)));
  assert(throws<FileSystemException>(File(directory.path).deleteSync));
  b.deleteSync();
  assert(throws<PathNotFoundException>(b.deleteSync));
  File(directory.path).deleteSync(recursive: true);
  assert(!directory.existsSync());
}

void copies(Directory home) {
  final from = File('${home.path}/from')..writeAsStringSync('new');
  final to = File('${home.path}/to')..writeAsStringSync('much longer');
  assert(from.copySync(to.path).readAsStringSync() == 'new');
  assert(from.copySync(from.path).readAsStringSync() == 'new');
  assert(throws<FileSystemException>(() => from.copySync(home.path)));
}

Future<void> failures(Directory home) async {
  final missing = File('${home.path}/missing');
  try {
    missing.readAsBytesSync();
    assert(false);
  } on PathNotFoundException catch (error) {
    assert(error.path == missing.path && error.osError!.errorCode == 2);
  }
  assert(await fails<PathNotFoundException>(missing.readAsString));
  missing.createSync(exclusive: true);
  assert(
    throws<PathExistsException>(() => missing.createSync(exclusive: true)),
  );
  missing.createSync();
  assert(throws<FileSystemException>(File(home.path).readAsBytesSync));
  assert(throws<FileSystemException>(File(home.path).openSync));
  File('${home.path}/deep/er/file').createSync(recursive: true);
  missing.writeAsBytesSync([0xff]);
  assert(throws<FileSystemException>(missing.readAsStringSync));
  assert(throws<ArgumentError>(() => File('a\u0000b')));
}

Future<void> overrides(Directory home) async {
  final paths = <String>[];
  IOOverrides.runZoned(
    () {
      File('x');
      IOOverrides.runZoned(
        () => File('y'),
        statSync: (path) => throw StateError(path),
      );
    },
    createFile: (path) {
      paths.add(path);
      return File.fromRawPath(utf8.encode('/$path'));
    },
  );
  assert(paths.join() == 'xy');
}

/// What is written to a pipe comes out of it.
/// Other events come while a large file is read, written or copied.
Future<void> pieces(Directory home) async {
  final file = File('${home.path}/large'), copy = File('${file.path}_copy');
  final bytes = Uint8List(5000001);
  for (var i = 0; i < bytes.length; i++) {
    bytes[i] = i * 7 >> 3;
  }
  bool isWhole(List<int> read) {
    assert(read.length == bytes.length);
    for (var i = 0; i < read.length; i++) {
      if (read[i] != bytes[i]) return false;
    }
    return true;
  }

  for (final operation in <Future<bool> Function()>[
    () async => (await file.writeAsBytes(bytes)).lengthSync() == bytes.length,
    () async => isWhole(await file.readAsBytes()),
    () async => isWhole((await file.copy(copy.path)).readAsBytesSync()),
    () async {
      final open = await copy.open(mode: FileMode.append);
      await open.setPosition(0);
      assert(isWhole(await open.read(6000000)));
      await open.setPosition(0);
      final buffer = Uint8List(bytes.length);
      assert(await open.readInto(buffer) == bytes.length && isWhole(buffer));
      await open.writeFrom(bytes, 1, 4000000);
      assert(open.lengthSync() == bytes.length + 3999999);
      await open.close();
      return true;
    },
  ]) {
    var events = 0;
    final timer = Timer.periodic(
      const Duration(microseconds: 1),
      (_) => events++,
    );
    assert(await operation());
    timer.cancel();
    assert(events > 3, '$events');
  }
  file.deleteSync();
  copy.deleteSync();
}

/// The encoding and the errors belong to the zone of the caller.
Future<void> zones(Directory home) async {
  final file = File('${home.path}/zone')..writeAsStringSync('text');
  await runZoned(
    () async {
      assert(await file.readAsString(encoding: const _Zoned()) == 'zone');
      try {
        await File('${file.path}/none').readAsString();
        assert(false);
      } on FormatException {
        // As the zone wants it.
      }
    },
    zoneValues: {#text: 'zone'},
    zoneSpecification: ZoneSpecification(
      errorCallback: (_, _, _, error, trace) =>
          AsyncError(const FormatException(), trace),
    ),
  );
}

final class const _Zoned() extends Encoding {
  @override
  String get name => 'zoned';
  @override
  Converter<String, List<int>> get encoder => utf8.encoder;
  @override
  Converter<List<int>, String> get decoder => const _ZoneText();
}

final class const _ZoneText() extends Converter<List<int>, String> {
  @override
  String convert(List<int> input) => Zone.current[#text] as String;
}

Future<void> pipes() async {
  for (final pipe in [await Pipe.create(), Pipe.createSync()]) {
    pipe.write.add(utf8.encode('Hello'));
    await pipe.write.flush();
    await pipe.write.close();
    assert(await utf8.decodeStream(pipe.read) == 'Hello');
  }
}

/// A lock holds for other processes alone.
Future<void> locks(Directory home) async {
  final path = '${home.path}/lock';
  final file = File(path).openSync(mode: FileMode.write)..lockSync();
  file
    ..unlockSync()
    ..lockSync(FileLock.shared, 1, 5);
  await file.lock(FileLock.blockingExclusive);
  assert(throws<RangeError>(() => file.lockSync(FileLock.shared, 5, 5)));
  file
    ..unlockSync()
    ..closeSync();
}
