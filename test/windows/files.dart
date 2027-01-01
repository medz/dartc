import 'dart:io';

/// What the documentation of `dart:io` and `Uri` says about Windows.
void main() {
  assert(Platform.isWindows && !Platform.isLinux && !Platform.isMacOS, '1');
  assert(
    Platform.pathSeparator == r'\' && Platform.lineTerminator == '\r\n',
    '2',
  );
  assert(Platform.environment['path'] == Platform.environment['PATH'], '3');
  assert(Platform.environment['PATH'] != null, '4');
  assert(Platform.environment.containsKey('pAtH'), '4a');
  assert(!Platform.environment.containsKey('not a variable'), '4b');
  assert(Platform.environment.keys.contains('pAtH'), '4c');
  assert(Platform.environment.keys.contains('PATH'), '4d');
  assert(Platform.environment.keys.length == Platform.environment.length, '4e');
  assert(Platform.numberOfProcessors > 0, '5');
  assert(Platform.localHostname.isNotEmpty, '6');
  assert(File(Platform.resolvedExecutable).existsSync(), '7');
  _paths();
  final directory = Directory.systemTemp.createTempSync('dartc-ä-');
  try {
    _files(directory);
    _locks(directory);
    _links(directory);
  } finally {
    directory.deleteSync(recursive: true);
  }
  assert(!directory.existsSync(), '8');
}

void _paths() {
  for (final (path, parent, isAbsolute) in [
    (r'C:\a\b', r'C:\a', true),
    (r'c:/a\', 'c:/', true),
    (r'C:\', r'C:\', true),
    (r'\\server\share', r'\\server\', true),
    (r'\a', r'\', false),
    (r'a/b\\c', 'a/b', false),
    ('a', '.', false),
    ('', '.', false),
    ('C:a', '.', false),
    ('1:/a', '1:', false),
  ]) {
    assert(FileSystemEntity.parentOf(path) == parent, path);
    assert(File(path).isAbsolute == isAbsolute, path);
  }
  final current = Directory.current.path;
  assert(File('a').absolute.path == '$current\\a', '9');
  assert(File(r'\a').absolute.path == '${current.substring(0, 2)}\\a', '10');
  assert('${Uri.file(r'C:\a b\c')}' == 'file:///C:/a%20b/c', '11');
  assert(Uri.parse('file:///C:/a%20b/c').toFilePath() == r'C:\a b\c', '12');
}

void _files(Directory directory) {
  final file = File('${directory.path}/text')..writeAsStringSync('a\nü');
  file.writeAsStringSync('+', mode: .append);
  assert(file.readAsStringSync() == 'a\nü+' && file.lengthSync() == 5, '13');
  final time = DateTime.utc(2001, 2, 3, 4, 5, 6);
  file.setLastModifiedSync(time);
  assert(file.lastModifiedSync().isAtSameMomentAs(time), '14');
  final status = file.statSync();
  assert(status.type == .file && status.size == 5, '15');
  assert(status.modeString() == 'rw-rw-rw-', status.modeString());
  final program = File('${directory.path}/run.Exe')..createSync();
  assert(program.statSync().modeString() == 'rwxrwxrwx', program.path);
  final result = Process.runSync('attrib', ['+R', program.path]);
  assert(result.exitCode == 0, '${result.stderr}');
  program.deleteSync();
  assert(!program.existsSync(), '15a');
  final inner = Directory('${directory.path}/a/b')..createSync(recursive: true);
  file.copySync('${inner.path}/copy');
  file.renameSync('${directory.path}/a/moved');
  final start = directory.path.length;
  final found = [
    for (final entity in directory.listSync(recursive: true))
      entity.path.substring(start).replaceAll('/', r'\'),
  ]..sort();
  assert(found.join(' ') == r'\a \a\b \a\b\copy \a\moved', '$found');
  _fails<PathNotFoundException>(file.readAsBytesSync);
  _fails<PathNotFoundException>(Directory('${directory.path}/x/y').createSync);
  _fails<FileSystemException>(directory.deleteSync);
  _fails<PathExistsException>(
    () => File('${inner.path}/copy').createSync(exclusive: true),
  );
  // Longer than what a path without a prefix can be.
  var deep = directory.path;
  for (var i = 0; i < 6; i++) {
    deep = '$deep\\${'d' * 50}';
  }
  Directory(deep).createSync(recursive: true);
  File('$deep\\file').writeAsStringSync('deep');
  assert(File('$deep\\file').readAsStringSync() == 'deep', '16');
}

void _locks(Directory directory) {
  final path = '${directory.path}/lock';
  final file = File(path).openSync(mode: .write)
    ..writeStringSync('0123456789')
    ..setPositionSync(4);
  final other = File(path).openSync(mode: .append);
  assert(String.fromCharCodes(file.readSync(3)) == '456', '17');
  file.lockSync(.exclusive, 0, 4);
  _fails<FileSystemException>(() => other.lockSync(.exclusive, 0, 4));
  other.lockSync(.exclusive, 4, 8);
  file.unlockSync(0, 4);
  other.lockSync(.exclusive, 0, 4);
  file.truncateSync(5);
  assert(file.lengthSync() == 5, '18');
  other.closeSync();
  file.closeSync();
}

void _links(Directory directory) {
  final target = Directory('${directory.path}/target')..createSync();
  File('${target.path}/inside').createSync();
  final link = Link('${directory.path}/link')..createSync(target.path);
  assert(FileSystemEntity.isLinkSync(link.path), '19');
  assert(FileSystemEntity.isDirectorySync(link.path), '20');
  assert(link.targetSync() == target.path.replaceAll('/', r'\'), '21');
  assert(File('${link.path}/inside').existsSync(), '22');
  assert(
    FileSystemEntity.identicalSync(
      link.resolveSymbolicLinksSync(),
      target.path,
    ),
  );
  link.deleteSync();
  assert(target.existsSync() && !link.existsSync(), '23');
}

void _fails<E>(void Function() action) {
  try {
    action();
  } on Object catch (error) {
    assert(error is E, '$error');
    return;
  }
  assert(false, 'No $E.');
}
