import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// What the documentation comments of dart:io say about processes.
Future<void> main() async {
  // Unless all is done.
  exitCode = 1;
  await results();
  await conversation();
  await environments();
  await failures();
  access();
  await killing();
  await detached();
  await pipes();
  await nothingRemains();
  // Reading either may itself take memory, so the greatest comes last.
  final memory = ProcessInfo.currentRss;
  assert(memory > 1 << 20);
  assert(ProcessInfo.maxRss >= memory);
  exitCode = 0;
}

Future<bool> fails<T>(Future<Object?> Function() body) async {
  try {
    await body();
  } on Object catch (error) {
    return error is T;
  }
  return false;
}

/// Only the superuser reads a file that nobody may read.
void access() {
  final file = File('${Directory.systemTemp.path}/access$pid')..createSync();
  Process.runSync('chmod', ['0', file.path]);
  final isSuperuser = Process.runSync('id', ['-u']).stdout == '0\n';
  try {
    file.readAsStringSync();
    assert(isSuperuser);
  } on PathAccessException catch (error) {
    assert(!isSuperuser && error.path == file.path);
  } finally {
    file.deleteSync();
  }
}

Future<void> results() async {
  const script = 'printf out; printf err >&2; exit 3';
  for (final result in [
    await Process.run('sh', ['-c', script]),
    Process.runSync('/bin/sh', ['-c', script]),
  ]) {
    assert(result.exitCode == 3);
    assert(result.stdout == 'out' && result.stderr == 'err');
  }
  final bytes = Process.runSync('printf', [r'\377'], stdoutEncoding: null);
  assert((bytes.stdout as List<int>).single == 255);

  // More than a pipe holds on both streams at once.
  const large =
      r'i=0; while [ $i -lt 3000 ]; do echo 0123456789012345678901234567; '
      r'echo 0123456789012345678901234567 >&2; i=$((i+1)); done';
  for (final result in [
    await Process.run('sh', ['-c', large]),
    Process.runSync('sh', ['-c', large]),
  ]) {
    assert((result.stdout as String).length == 87000);
    assert((result.stderr as String).length == 87000);
  }
  final killed = await Process.run('sh', ['-c', r'kill -9 $$']);
  assert(killed.exitCode == -9);
  // This one gets the streams of the program, whose standard output is open.
  final inheriting = await Process.start('sh', [
    '-c',
    'test -e /dev/fd/1 && exit 4',
  ], mode: .inheritStdio);
  assert(await inheriting.exitCode == 4);
}

Future<void> conversation() async {
  final process = await Process.start('cat', []);
  final lines = StreamIterator(
    process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
  );
  process.stdin.writeln('one');
  assert(await lines.moveNext() && lines.current == 'one');
  process.stdin.writeln('two');
  assert(await lines.moveNext() && lines.current == 'two');
  // More than a pipe holds.
  final long = 'x' * 500000;
  process.stdin.writeln(long);
  assert(await lines.moveNext() && lines.current == long);
  await process.stdin.close();
  assert(!await lines.moveNext());
  assert(await process.exitCode == 0);
  assert(!process.kill());
}

Future<void> environments() async {
  final directory = Directory.systemTemp.resolveSymbolicLinksSync();
  final result = await Process.run(
    '/bin/sh',
    ['-c', r'pwd; echo "$A|$HOME"'],
    workingDirectory: directory,
    environment: {'A': 'b=c'},
    includeParentEnvironment: false,
  );
  assert(result.stdout == '$directory\nb=c|\n');
  final shell = await Process.run('echo', ["it's", r'$x "'], runInShell: true);
  assert(shell.stdout == 'it\'s \$x "\n');
  assert(
    Platform.environment['PATH'] ==
        Process.runSync('sh', ['-c', r'printf %s "$PATH"']).stdout,
  );
  await paths();
}

/// The documentation of [Process.start] says for macOS that the `PATH` of the
/// parent finds a program. Elsewhere it is the one that is given.
Future<void> paths() async {
  final home = Directory.systemTemp.createTempSync('path_');
  final tool = File('${home.path}/some-tool')
    ..writeAsStringSync('#!/bin/sh\necho found');
  await Process.run('chmod', ['+x', tool.path]);
  Future<ProcessResult> run(String name, String path) =>
      Process.run(name, [], environment: {'PATH': path});
  if (Platform.isMacOS) {
    assert(await fails<ProcessException>(() => run('some-tool', home.path)));
    assert((await run('true', home.path)).exitCode == 0);
  } else {
    assert((await run('some-tool', home.path)).stdout == 'found\n');
    assert(await fails<ProcessException>(() => run('true', home.path)));
  }
  home.deleteSync(recursive: true);
}

Future<void> failures() async {
  assert(await fails<ProcessException>(() => Process.run('no-such', [])));
  assert(await fails<ProcessException>(() => Process.run('/no/such', [])));
  assert(
    await fails<ProcessException>(
      () => Process.run('ls', [], workingDirectory: '/no/such'),
    ),
  );
  // A process that does not read its input is no harm for this one.
  final process = await Process.start('true', []);
  await process.exitCode;
  process.stdin.done.ignore();
  process.stdin.write('x' * 100000);
  assert(await fails<FileSystemException>(process.stdin.flush));
}

/// Its end tells of the signal that ended it.
Future<void> killing() async {
  final process = await Process.start('sleep', ['60']);
  assert(process.kill());
  assert(await process.exitCode == -15);
}

Future<void> detached() async {
  final process = await Process.start('cat', [], mode: .detachedWithStdio);
  process.stdin.write('hi');
  await process.stdin.close();
  assert(await process.stdout.transform(utf8.decoder).join() == 'hi');
  assert(await fails<StateError>(() => process.exitCode));
  final alone = await Process.start('sleep', ['0'], mode: .detached);
  assert(alone.pid > 0);
  assert(await fails<StateError>(() async => alone.stdout));
  // Their end is noticed too, and then no signal reaches them.
  for (final other in [process, alone]) {
    while (other.kill()) {
      await Process.run('true', []);
    }
  }
}

Future<void> pipes() async {
  final pipe = await Pipe.create();
  final text = pipe.read.transform(utf8.decoder).join();
  pipe.write.add('Hello World!'.codeUnits);
  await pipe.write.flush();
  pipe.write.write('x' * 200000);
  await pipe.write.close();
  assert(await text == 'Hello World!${'x' * 200000}');
}

/// Neither descriptors nor processes that are over.
Future<void> nothingRemains() async {
  int descriptors() => Directory('/dev/fd').listSync().length;
  await Process.run('true', []);
  final before = descriptors();
  for (var i = 0; i < 20; i++) {
    await Process.run('true', []);
    Process.runSync('true', []);
    await fails<ProcessException>(() => Process.run('/no/such', []));
  }
  assert(descriptors() == before);
  final children = Process.runSync('ps', ['-o', 'stat=,ppid=', '-ax']);
  assert(
    !(children.stdout as String)
        .split('\n')
        .any((line) => line.startsWith('Z') && line.trim().endsWith(' $pid')),
  );
}
