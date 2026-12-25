import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// What the documentation of `dart:io` says about processes on Windows. The
/// other side is this program, which an argument tells what to do.
Future<void> main(List<String> arguments) async {
  switch (arguments) {
    case ['tell', ...final rest]:
      stdout.write(jsonEncode([rest, Directory.current.path]));
      stderr.write(Platform.environment['tOlD']);
      exitCode = 0x12345678;
    case ['print']:
      print('one\ntwo');
    case ['repeat']:
      await stdout.addStream(stdin);
    case ['fill']:
      for (var i = 0; i < 3000; i++) {
        stdout.write('0123456789' * 3);
        stderr.write('0123456789' * 3);
      }
    case ['wait']:
      sleep(const Duration(minutes: 1));
    default:
      // Unless all is done.
      exitCode = 1;
      for (final (name, step) in [
        ('results', _results),
        ('conversation', _conversation),
        ('failures', _failures),
        ('ends', _ends),
        ('pipes', _pipes),
        ('encoding', _encoding),
      ]) {
        stderr.writeln(name);
        await step();
      }
      assert(ProcessInfo.currentRss > 1 << 20);
      exitCode = 0;
  }
}

final _program = Platform.resolvedExecutable;

Future<void> _results() async {
  const parts = [
    '', 'a b', r'c\', r'd e\', 'f"g', r'h\"i', '%PATH%', 'ä&|^', //
    r'j\\"', r'k l\\', 'm\tn', '(o)!<p>', '😀 q',
  ];
  final directory = Directory.systemTemp.resolveSymbolicLinksSync();
  for (final inShell in [false, true]) {
    final environment = {'Told': 'ü=1'};
    for (final result in [
      await Process.run(
        _program,
        ['tell', ...parts],
        workingDirectory: directory,
        environment: environment,
        runInShell: inShell,
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      ),
      Process.runSync(
        _program,
        ['tell', ...parts],
        workingDirectory: directory,
        environment: environment,
        runInShell: inShell,
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      ),
    ]) {
      assert(result.exitCode == 0x12345678, '${result.exitCode}');
      final [told as List, place as String] =
          jsonDecode(result.stdout as String) as List;
      assert(told.join('\n') == parts.join('\n'), '$told');
      assert(FileSystemEntity.identicalSync(place, directory), place);
      assert(result.stderr == 'ü=1', '${result.stderr}');
    }
  }
  final printed = Process.runSync(_program, ['print']).stdout as String;
  assert(printed == 'one\r\ntwo\r\n', jsonEncode(printed));
  // More than a pipe holds on both streams at once.
  for (final result in [
    await Process.run(_program, ['fill']),
    Process.runSync(_program, ['fill']),
  ]) {
    assert((result.stdout as String).length == 90000);
    assert((result.stderr as String).length == 90000);
  }
}

Future<void> _conversation() async {
  for (final mode in [
    ProcessStartMode.normal,
    ProcessStartMode.detachedWithStdio,
  ]) {
    final process = await Process.start(_program, ['repeat'], mode: mode);
    final lines = StreamIterator(
      process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
    );
    for (final text in ['one', 'x' * 500000]) {
      process.stdin.writeln(text);
      assert(await lines.moveNext() && lines.current == text);
    }
    await process.stdin.close();
    assert(!await lines.moveNext());
    if (mode == .normal) assert(await process.exitCode == 0);
  }
}

Future<void> _failures() async {
  await _fails<ProcessException>(() => Process.run('no-such', []));
  await _fails<ProcessException>(
    () => Process.run(_program, ['tell'], workingDirectory: r'C:\no\such'),
  );
  final process = await Process.start(_program, ['tell']);
  await process.exitCode;
  process.stdin.done.ignore();
  process.stdin.write('x' * 200000);
  await _fails<FileSystemException>(process.stdin.flush);
}

Future<void> _ends() async {
  final process = await Process.start(_program, ['wait']);
  assert(process.kill(), 'kill');
  await process.exitCode;
  assert(!process.kill(), 'kill after the end');
  final alone = await Process.start(_program, ['wait'], mode: .detached);
  assert(alone.pid > 0 && Process.killPid(alone.pid), 'alone');
  await _fails<SignalException>(() => ProcessSignal.sigkill.watch().first);
  await ProcessSignal.sigint.watch().listen(null).cancel();
}

Future<void> _pipes() async {
  final pipe = await Pipe.create();
  final text = pipe.read.transform(utf8.decoder).join();
  pipe.write.write('x' * 200000);
  await pipe.write.close();
  assert(await text == 'x' * 200000);
}

/// The active code page has these on every machine, if in different bytes.
Future<void> _encoding() async {
  const text = 'a~Z';
  final bytes = systemEncoding.encode(text);
  assert(systemEncoding.decode(bytes) == text);
  final parts = Stream.fromIterable([
    for (final byte in bytes) [byte],
  ]);
  assert(await parts.transform(systemEncoding.decoder).join() == text);
  assert(systemEncoding.encode('\u{1f600}').isNotEmpty);
}

Future<void> _fails<E>(Future<Object?> Function() action) async {
  try {
    await action();
  } on Object catch (error) {
    assert(error is E, '$error');
    return;
  }
  assert(false, 'No $E.');
}
