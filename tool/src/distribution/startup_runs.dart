import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

@Native<Int32 Function(Int32)>(symbol: 'posix_openpt')
external int _openTerminal(int mode);
@Native<Int32 Function(Int32)>(symbol: 'grantpt')
external int _grant(int fd);
@Native<Int32 Function(Int32)>(symbol: 'unlockpt')
external int _unlock(int fd);
@Native<Pointer<Uint8> Function(Int32)>(symbol: 'ptsname')
external Pointer<Uint8> _terminalName(int fd);
@Native<Int32 Function(Int32)>(symbol: 'close')
external int _close(int fd);

/// Each complete short run exercises the path before a compiler input is read.
/// The last run additionally records data used while compiling a normal program.
Future<List<List<int>>> startupRuns(
  File executable,
  File trace,
  Directory work,
) async {
  final entry = File.fromUri(work.uri.resolve('startup.dart'));
  await entry.writeAsString("void main() { print('Hello, world.'); }\n");
  final exe = executable.absolute.path;
  final output = File.fromUri(work.uri.resolve('startup-program')).path;
  final log = <List<int>>[];
  for (final args in <List<String>>[
    [],
    ['--help'],
    ['--kind'],
    ['--unknown-option'],
    ['--target=invalid'],
    ['--tls-provider=invalid'],
    ['--kind=invalid'],
    ['--define=invalid'],
    ['-Ddart.invalid=true'],
    ['--unknown-é-界'],
    ['--unknown-😃'],
    [
      '--symbols',
      '--enable-asserts',
      '-Dkey=value',
      '--kind=exe',
      '--tls-provider=system',
      '--target=macos-arm64',
      '--header=h',
      '-o',
      'o',
      'a',
    ],
    ['--install-name=lib', '-o', 'o', 'a'],
  ]) {
    log.add(await _run(trace, exe, args));
  }
  final destination = File.fromUri(work.uri.resolve('startup-output')).path;
  final (name, descriptor) = _terminal();
  try {
    for (final device in [destination, '/dev/null', name]) {
      for (final args in <List<String>>[
        ['-h'],
        [],
      ]) {
        log.add(
          await _run(trace, '/bin/sh', [
            '-c',
            r'out=$1; shift; exec "$@" >"$out" 2>&1',
            'dartc',
            device,
            exe,
            ...args,
          ]),
        );
      }
    }
  } finally {
    _close(descriptor);
  }
  log.add(await _run(trace, exe, [entry.path, '-o', output]));
  return log;
}

(String, int) _terminal() {
  final fd = _openTerminal(2);
  if (fd < 0 || _grant(fd) != 0 || _unlock(fd) != 0) {
    if (fd >= 0) _close(fd);
    throw const FileSystemException('Cannot open the training terminal.');
  }
  final p = _terminalName(fd);
  var end = 0;
  while (p[end] != 0) {
    end++;
  }
  return (utf8.decode(p.asTypedList(end)), fd);
}

Future<List<int>> _run(File trace, String exe, List<String> args) async {
  await trace.writeAsBytes(const []);
  final r = await Process.run(exe, args);
  if (r.exitCode != 0 && r.exitCode != 64) {
    throw ProcessException(exe, args, r.stderr.toString(), r.exitCode);
  }
  final bytes = ByteData.sublistView(await trace.readAsBytes());
  return [
    for (var at = 0; at < bytes.lengthInBytes; at += 4)
      bytes.getUint32(at, Endian.little),
  ];
}
