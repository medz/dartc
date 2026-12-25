import 'dart:async';
import 'dart:io';

/// What the documentation comments of dart:io say about directories and links.
Future<void> main() async {
  final home = Directory.systemTemp.createTempSync('directories_');
  final before = Directory.current.path;
  try {
    creation(home);
    await listing(home);
    links(home);
    await entries(home);
    status(home);
    Directory.current = home;
    relative(home);
  } finally {
    Directory.current = before;
    home.deleteSync(recursive: true);
  }
  paths();
}

bool throws<T>(void Function() body) {
  try {
    body();
  } on Object catch (error) {
    return error is T;
  }
  return false;
}

void creation(Directory home) {
  final deep = Directory('${home.path}/a/b/c');
  assert(throws<PathNotFoundException>(deep.createSync));
  deep
    ..createSync(recursive: true)
    ..createSync()
    ..createSync(recursive: true);
  assert(deep.existsSync() && !File(deep.path).existsSync());
  Directory('${home.path}/d/e/').createSync(recursive: true);
  assert(throws<FileSystemException>(deep.parent.deleteSync));
  final file = File('${deep.path}/f')..createSync();
  assert(throws<FileSystemException>(Directory(file.path).createSync));
  assert(throws<FileSystemException>(Directory(file.path).deleteSync));
  final moved = deep.renameSync('${home.path}/d/e');
  assert(File('${moved.path}/f').existsSync() && !deep.existsSync());
  Directory('${home.path}/a').deleteSync(recursive: true);
  assert(throws<FileSystemException>(() => deep.renameSync('x')));
  moved.parent.deleteSync(recursive: true);
  final first = home.createTempSync('t'), second = home.createTempSync('t');
  assert(first.path != second.path);
  assert(first.path.startsWith('${home.path}/t'));
}

Future<void> listing(Directory home) async {
  final top = Directory('${home.path}/top')..createSync();
  final inner = Directory('${top.path}/inner')..createSync();
  File('${top.path}/file').createSync();
  File('${inner.path}/ünï').createSync();
  Link('${inner.path}/loop').createSync(top.path);
  Link('${top.path}/broken').createSync('nowhere');
  Link('${top.path}/tofile').createSync('file');
  final names = <String, String>{'File': '', 'Directory': '', 'Link': ''};
  String kinds(List<FileSystemEntity> found) {
    names.updateAll((_, _) => '');
    final paths = [
      for (final entity in found)
        '${switch (entity) {
          File() => 'F',
          Directory() => 'D',
          _ => 'L',
        }}${entity.path.substring(top.path.length)}',
    ]..sort();
    return paths.join(' ');
  }

  assert(kinds(top.listSync()) == 'D/inner F/file F/tofile L/broken');
  assert(
    kinds(top.listSync(followLinks: false)) ==
        'D/inner F/file L/broken L/tofile',
  );
  // A link back is not followed twice in one descent.
  const all = 'D/inner F/file F/inner/ünï F/tofile L/broken L/inner/loop';
  assert(kinds(top.listSync(recursive: true)) == all);
  assert(kinds(await top.list(recursive: true).toList()) == all);
  assert(
    throws<PathNotFoundException>(
      () => Directory('${home.path}/none').listSync(),
    ),
  );
  var isMissing = false;
  await Directory('${home.path}/none').list().handleError((Object error) {
    isMissing = error is PathNotFoundException;
  }).drain<void>();
  assert(isMissing);

  // More entries than one call of the system gives.
  final many = Directory('${home.path}/many')..createSync();
  for (var i = 0; i < 1500; i++) {
    File('${many.path}/a-rather-long-name-$i').createSync();
  }
  assert({for (final file in many.listSync()) file.path}.length == 1500);
  assert(await many.list().length == 1500);
  await many.list().first;
}

/// What another class for the entities at a path inherits.
final class Entry(@override final String path) extends FileSystemEntity {
  @override
  Future<bool> exists() async => existsSync();
  @override
  bool existsSync() => FileSystemEntity.typeSync(path) != .notFound;
  @override
  Future<FileSystemEntity> rename(String newPath) async => renameSync(newPath);
  @override
  FileSystemEntity renameSync(String newPath) => File(path).renameSync(newPath);
  @override
  FileSystemEntity get absolute => this;
}

Future<void> entries(Directory home) async {
  final directory = Directory('${home.path}/entries')..createSync();
  final link = Link('${home.path}/entry')..createSync(directory.path);
  final file = File('${directory.path}/file')..createSync();
  assert(throws<FileSystemException>(Entry(directory.path).deleteSync));
  Entry(link.path).deleteSync();
  assert(!link.existsSync() && file.existsSync());
  assert((await Entry(file.path).delete()).path == file.path);
  assert(!file.existsSync());
  file.createSync();
  await Entry(directory.path).delete(recursive: true);
  assert(!directory.existsSync());
}

void links(Directory home) {
  final target = File('${home.path}/target')..writeAsStringSync('x');
  final link = Link('${home.path}/link')..createSync('target');
  assert(link.existsSync() && link.targetSync() == 'target');
  assert(File(link.path).readAsStringSync() == 'x');
  assert(FileSystemEntity.isLinkSync(link.path));
  assert(FileSystemEntity.isFileSync(link.path));
  assert(!FileSystemEntity.identicalSync(link.path, target.path));
  assert(FileSystemEntity.identicalSync('${home.path}/./target', target.path));
  assert(link.resolveSymbolicLinksSync() == target.resolveSymbolicLinksSync());
  link.updateSync('nowhere');
  assert(link.existsSync() && !File(link.path).existsSync());
  assert(throws<PathNotFoundException>(link.resolveSymbolicLinksSync));
  assert(throws<FileSystemException>(File(link.path).deleteSync));
  assert(throws<PathExistsException>(() => link.createSync('other')));
  assert(throws<FileSystemException>(Link(target.path).targetSync));
  final renamed = link.renameSync('${home.path}/other');
  assert(renamed.targetSync() == 'nowhere');
  renamed.deleteSync();
  assert(throws<PathNotFoundException>(renamed.deleteSync));
  assert(target.existsSync());
}

void status(Directory home) {
  final file = File('${home.path}/status')..writeAsStringSync('12345');
  final found = file.statSync();
  assert(found.type == FileSystemEntityType.file && found.size == 5);
  assert(found.modeString() == 'rw-r--r--');
  final age = DateTime.now().difference(found.modified);
  assert(age.abs() < const Duration(minutes: 1));
  final none = FileStat.statSync('${home.path}/none');
  assert(none.type == FileSystemEntityType.notFound);
  assert(
    FileSystemEntity.typeSync(home.path) == FileSystemEntityType.directory,
  );
}

void relative(Directory home) {
  File('here').writeAsStringSync('h');
  assert(File('${home.path}/here').readAsStringSync() == 'h');
  assert(File('here').absolute.path == '${Directory.current.path}/here');
  final temporary = Directory('').createTempSync('rel');
  assert(!temporary.isAbsolute && temporary.existsSync());
  // The base is that of the moment.
  final outer = Uri.base;
  Directory.current = temporary;
  assert(Uri.base == Uri.directory(Directory.current.path));
  assert('${Uri.base}' == '$outer${temporary.path}/');
  Directory.current = '..';
  assert(Uri.base == outer);
  temporary.deleteSync();
}

void paths() {
  assert(FileSystemEntity.parentOf('/a/b') == '/a');
  assert(FileSystemEntity.parentOf('/a/b//') == '/a');
  assert(FileSystemEntity.parentOf('/a') == '/');
  assert(FileSystemEntity.parentOf('/') == '/');
  assert(FileSystemEntity.parentOf('a//b') == 'a');
  assert(FileSystemEntity.parentOf('a') == '.');
  assert(Directory('/a b').uri == Uri.parse('file:///a%20b/'));
  assert(File.fromUri(Uri.parse('file:///a%20b')).path == '/a b');
}
