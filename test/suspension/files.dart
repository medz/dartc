// What a program writes to a file is what it reads there, whole or in parts,
// at once or later. `src/sdk/std/io` declares each member.
import 'dart:convert';
import 'dart:io';

void main() async {
  final directory = Directory.systemTemp.createTempSync('dartc-files-');
  try {
    final file = File('${directory.path}/text');
    file.writeAsStringSync('one\nzwei: ä\n');
    print(file.readAsLinesSync());
    await file.writeAsBytes([51, 10], mode: FileMode.append);
    print(await file.length());
    final lines = file
        .openRead(4)
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    await for (final line in lines) {
      print(line);
    }
    final sink = file.openWrite();
    sink
      ..write('a')
      ..writeAll([1, 2], ',');
    await sink.close();
    print(file.readAsStringSync());
    final link = Link('${directory.path}/link')..createSync(file.path);
    print(
      link.resolveSymbolicLinksSync() == file.resolveSymbolicLinksSync() &&
          FileSystemEntity.typeSync(link.path, followLinks: false) == .link,
    );
    print(
      directory.listSync().map((e) => e.uri.pathSegments.last).toList()..sort(),
    );
  } finally {
    directory.deleteSync(recursive: true);
  }
  print(directory.existsSync());
  stdout.writeln('done');
}
