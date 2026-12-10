/// Starts a command in a new process group for `runBounded` in `process.dart`.
///
/// It replaces itself with the command, which keeps its process ID, so the
/// caller sees the command's own exit status and streams. With
/// `--full-stdout`, it instead runs the command with standard output on a full
/// nonblocking pipe and forwards what the command writes.
///
/// It uses only `dart:ffi`, so `dart compile exe` needs no package config, and
/// it starts no `dart:io` process, whose reaper would race its `waitpid`.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

/// Begins the message of a failure before the command ran.
const failure = 'dartc test trampoline: ';

final _libc = DynamicLibrary.process();

final _malloc = _libc
    .lookupFunction<
      Pointer<Uint8> Function(IntPtr),
      Pointer<Uint8> Function(int)
    >('malloc');
final _setpgid = _libc
    .lookupFunction<Int32 Function(Int32, Int32), int Function(int, int)>(
      'setpgid',
    );
final _execvp = _libc
    .lookupFunction<
      Int32 Function(Pointer<Uint8>, Pointer<Pointer<Uint8>>),
      int Function(Pointer<Uint8>, Pointer<Pointer<Uint8>>)
    >('execvp');
final _read = _libc
    .lookupFunction<
      IntPtr Function(Int32, Pointer<Uint8>, IntPtr),
      int Function(int, Pointer<Uint8>, int)
    >('read');
final _write = _libc
    .lookupFunction<
      IntPtr Function(Int32, Pointer<Uint8>, IntPtr),
      int Function(int, Pointer<Uint8>, int)
    >('write');
final _close = _libc.lookupFunction<Int32 Function(Int32), int Function(int)>(
  'close',
);
final _pipe = _libc
    .lookupFunction<
      Int32 Function(Pointer<Int32>),
      int Function(Pointer<Int32>)
    >('pipe');
final _fcntl = _libc
    .lookupFunction<
      Int32 Function(Int32, Int32, VarArgs<(Int32,)>),
      int Function(int, int, int)
    >('fcntl');
final _waitpid = _libc
    .lookupFunction<
      Int32 Function(Int32, Pointer<Int32>, Int32),
      int Function(int, Pointer<Int32>, int)
    >('waitpid');
final _actionsInit = _libc
    .lookupFunction<
      Int32 Function(Pointer<Uint8>),
      int Function(Pointer<Uint8>)
    >('posix_spawn_file_actions_init');
final _actionsDup2 = _libc
    .lookupFunction<
      Int32 Function(Pointer<Uint8>, Int32, Int32),
      int Function(Pointer<Uint8>, int, int)
    >('posix_spawn_file_actions_adddup2');
final _spawnp = _libc
    .lookupFunction<
      Int32 Function(
        Pointer<Int32>,
        Pointer<Uint8>,
        Pointer<Uint8>,
        Pointer<Uint8>,
        Pointer<Pointer<Uint8>>,
        Pointer<Pointer<Uint8>>,
      ),
      int Function(
        Pointer<Int32>,
        Pointer<Uint8>,
        Pointer<Uint8>,
        Pointer<Uint8>,
        Pointer<Pointer<Uint8>>,
        Pointer<Pointer<Uint8>>,
      )
    >('posix_spawnp');

void main(List<String> arguments) {
  final split = arguments.indexOf('--');
  if (split < 0 || split == arguments.length - 1) {
    _fail('usage: [--full-stdout] -- command...');
  }
  final options = arguments.sublist(0, split);
  if (options.any((option) => option != '--full-stdout')) {
    _fail('unknown option in $options');
  }
  if (_setpgid(0, 0) != 0) _fail('setpgid failed');
  final argv = _strings(arguments.sublist(split + 1));
  if (options.isNotEmpty) exit(_throughFullPipe(argv));
  _execvp(argv[0], argv);
  _fail('cannot run ${arguments[split + 1]}');
}

/// Runs [argv] with standard output on a pipe that is already full and
/// nonblocking, then drains the pipe to this process's standard output.
int _throughFullPipe(Pointer<Pointer<Uint8>> argv) {
  final ends = _malloc(8).cast<Int32>();
  if (_pipe(ends) != 0) _fail('pipe failed');
  final (reader, writer) = (ends[0], ends[1]);
  const getFlags = 3, setFlags = 4, setDescriptor = 2, closeOnExec = 1;
  final nonblocking = Platform.isMacOS ? 0x4 : 0x800;
  _fcntl(writer, setFlags, _fcntl(writer, getFlags, 0) | nonblocking);
  _fcntl(reader, setDescriptor, closeOnExec);
  _fcntl(writer, setDescriptor, closeOnExec);
  final buffer = _malloc(1 << 16);
  var filled = 0;
  for (final block in [4096, 1]) {
    for (int n; (n = _write(writer, buffer, block)) > 0;) {
      filled += n;
    }
  }
  final actions = _malloc(512);
  final pid = _malloc(4).cast<Int32>();
  if (_actionsInit(actions) != 0 ||
      _actionsDup2(actions, writer, 1) != 0 ||
      _spawnp(pid, argv[0], actions, nullptr, argv, _environment()) != 0) {
    _fail('cannot run ${_text(argv[0])}');
  }
  _close(writer);
  // Gives a writer that drops the line a chance to exit before draining.
  final status = _malloc(4).cast<Int32>();
  final watch = Stopwatch()..start();
  var exited = false;
  while (!exited && watch.elapsedMilliseconds < 100) {
    exited = _waitpid(pid.value, status, 1) == pid.value;
    if (!exited) sleep(const Duration(milliseconds: 1));
  }
  for (int n; filled > 0 && (n = _read(reader, buffer, filled)) > 0;) {
    filled -= n;
  }
  for (int n; (n = _read(reader, buffer, 1 << 16)) > 0;) {
    _write(1, buffer, n);
  }
  if (!exited) _waitpid(pid.value, status, 0);
  final signal = status.value & 0x7f;
  return signal == 0 ? (status.value >> 8) & 0xff : 128 + signal;
}

Pointer<Pointer<Uint8>> _environment() => Platform.isMacOS
    ? _libc
          .lookupFunction<
            Pointer<Pointer<Pointer<Uint8>>> Function(),
            Pointer<Pointer<Pointer<Uint8>>> Function()
          >('_NSGetEnviron')()
          .value
    : _libc.lookup<Pointer<Pointer<Uint8>>>('environ').value;

/// A null-terminated array of null-terminated copies of [values].
Pointer<Pointer<Uint8>> _strings(List<String> values) {
  final array = _malloc(8 * (values.length + 1)).cast<Pointer<Uint8>>();
  for (final (i, value) in values.indexed) {
    array[i] = _string(value);
  }
  array[values.length] = nullptr;
  return array;
}

Pointer<Uint8> _string(String value) {
  final bytes = utf8.encode(value);
  final copy = _malloc(bytes.length + 1);
  copy.asTypedList(bytes.length).setAll(0, bytes);
  copy[bytes.length] = 0;
  return copy;
}

String _text(Pointer<Uint8> string) {
  var length = 0;
  while (string[length] != 0) {
    length++;
  }
  return utf8.decode(string.asTypedList(length), allowMalformed: true);
}

Never _fail(String message) {
  final bytes = utf8.encode('$failure$message\n');
  final copy = _malloc(bytes.length)
    ..asTypedList(bytes.length).setAll(0, bytes);
  _write(2, copy, bytes.length);
  exit(127);
}
