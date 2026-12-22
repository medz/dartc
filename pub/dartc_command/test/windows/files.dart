import 'dart:io';

/// What the documentation of `dart:io` and `Uri` says about Windows.
void main() {
  assert(Platform.isWindows && !Platform.isLinux && !Platform.isMacOS);
  assert(Platform.pathSeparator == r'\' && Platform.lineTerminator == '\r\n');
  assert(Platform.environment['path'] == Platform.environment['PATH']);
  assert(Platform.environment['PATH'] != null);
  assert(Platform.numberOfProcessors > 0);
  assert(Platform.localHostname.isNotEmpty);
  assert(File(Platform.resolvedExecutable).existsSync());
  _paths();
  final directory = Directory.systemTemp.createTempSync('dartc-ä-');
  try {
    _files(directory);
    _locks(directory);
    _links(directory);
  } finally {
    directory.deleteSync(recursive: true);
  }
  assert(!directory.existsSync());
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
  ]) {
    assert(FileSystemEntity.parentOf(path) == parent, path);
    assert(File(path).isAbsolute == isAbsolute, path);
  }
  final current = Directory.current.path;
  assert(File('a').absolute.path == '$current\\a');
  assert(File(r'\a').absolute.path == '${current.substring(0, 2)}\\a');
  assert('${Uri.file(r'C:\a b\c')}' == 'file:///C:/a%20b/c');
  assert(Uri.parse('file:///C:/a%20b/c').toFilePath() == r'C:\a b\c');
}

void _files(Directory directory) {
  final file = File('${directory.path}/text')..writeAsStringSync('a\nü');
  file.writeAsStringSync('+', mode: .append);
  assert(file.readAsStringSync() == 'a\nü+' && file.lengthSync() == 5);
  final time = DateTime.utc(2001, 2, 3, 4, 5, 6);
  file.setLastModifiedSync(time);
  assert(file.lastModifiedSync().isAtSameMomentAs(time));
  final status = file.statSync();
  assert(status.type == .file && status.size == 5);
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
  assert(File('$deep\\file').readAsStringSync() == 'deep');
}

void _locks(Directory directory) {
  final path = '${directory.path}/lock';
  final file = File(path).openSync(mode: .write)
    ..writeStringSync('0123456789')
    ..setPositionSync(4);
  final other = File(path).openSync(mode: .append);
  assert(String.fromCharCodes(file.readSync(3)) == '456');
  file.lockSync(.exclusive, 0, 4);
  _fails<FileSystemException>(() => other.lockSync(.exclusive, 0, 4));
  other.lockSync(.exclusive, 4, 8);
  file.unlockSync(0, 4);
  other.lockSync(.exclusive, 0, 4);
  file.truncateSync(5);
  assert(file.lengthSync() == 5);
  other.closeSync();
  file.closeSync();
}

void _links(Directory directory) {
  final target = Directory('${directory.path}/target')..createSync();
  File('${target.path}/inside').createSync();
  final link = Link('${directory.path}/link')..createSync(target.path);
  assert(FileSystemEntity.isLinkSync(link.path));
  assert(FileSystemEntity.isDirectorySync(link.path));
  assert(link.targetSync() == target.path);
  assert(File('${link.path}/inside').existsSync());
  assert(
    FileSystemEntity.identicalSync(
      link.resolveSymbolicLinksSync(),
      target.path,
    ),
  );
  link.deleteSync();
  assert(target.existsSync() && !link.existsSync());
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
