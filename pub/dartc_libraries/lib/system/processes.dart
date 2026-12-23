part of 'system.dart';

int processId() => isDarwin
    ? _getpid()
    : isWindows
    ? _currentProcessId()
    : systemCall(_Call.processId);

/// Ends the program with the low eight bits of [status], or all that Windows
/// takes.
Never exitProgram(int status) {
  isDarwin
      ? _exit(status)
      : isWindows
      ? _exitProcess(status)
      : systemCall(_Call.exitAll, status);
  throw StateError('The program is over');
}

int sendSignal(int process, int signal) => isDarwin
    ? _checked(_kill(process, signal))
    : isWindows
    ? _endWindowsProcess(process)
    : systemCall(_Call.kill, process, signal);

/// The program as the system finds it for [name]: a name without a slash is in
/// one of the directories of `PATH`. Null if there is none. Windows looks for
/// it when it starts.
String? findProgram(String name) {
  if (isWindows || name.contains('/')) return name;
  final directories = environment['PATH'] ?? '/usr/bin:/bin';
  for (final directory in directories.split(':')) {
    final path = directory.isEmpty ? name : '$directory/$name';
    const forAnyone = 0x49;
    final status = FileStatus.ofPath(toCString(path), followsLinks: true);
    if (status != null &&
        status.kind == .file &&
        status.mode & forAnyone != 0) {
      return path;
    }
  }
  return null;
}

/// Starts [program] and gives the number of its process, or an error code. It
/// gets [files] as 0, 1 and 2, or those of this program if that is null, and a
/// session of its own if it [isDetached].
int startProcess({
  required String program,
  required List<String> arguments,
  required Map<String, String> environment,
  required String? directory,
  required (int, int, int)? files,
  required bool isDetached,
  required bool runsInShell,
}) {
  final given = [
    program,
    ...arguments,
    for (final MapEntry(:key, :value) in environment.entries) '$key=$value',
    ?directory,
  ];
  if (given.where((text) => text.contains('\x00')).firstOrNull
      case final text?) {
    throw ArgumentError.value(text, 'text', 'Contains a zero');
  }
  if (isWindows) {
    return _startWindowsProcess(
      program: program,
      arguments: arguments,
      environment: environment,
      directory: directory,
      files: files,
      isDetached: isDetached,
      runsInShell: runsInShell,
    );
  }
  if (runsInShell) {
    String quoted(String text) => "'${text.replaceAll("'", r"'\''")}'";
    arguments = [
      '-c',
      [program, ...arguments].map(quoted).join(' '),
    ];
    program = '/bin/sh';
  }
  return _ProcessStart(
    program: program,
    arguments: arguments,
    environment: environment,
    directory: directory,
    files: files,
    isDetached: isDetached,
  )._start();
}

/// What a new process starts with. One block holds it all, since addresses of
/// blocks may change.
final class _ProcessStart._(
  final Bytes _bytes,

  // Offsets in the block. That of the directory is -1 if there is none.
  final int _program,
  final int _directory,
  final int _arguments,
  final int _environment, {

  /// The descriptors that the process gets as 0, 1 and 2, or null for those of
  /// this one.
  required final (int, int, int)? _files,

  /// Whether the process gets a session of its own.
  required final bool _isDetached,
}) {
  factory({
    required String program,
    required List<String> arguments,
    required Map<String, String> environment,
    required String? directory,
    required (int, int, int)? files,
    required bool isDetached,
  }) {
    final texts = [
      program,
      ...arguments,
      for (final MapEntry(:key, :value) in environment.entries) '$key=$value',
      ?directory,
    ];
    final encoded = utf8.encode(texts.map((text) => '$text\x00').join());
    // The first argument is the name of the program itself.
    final tables = (texts.length + 3) * 8;
    final bytes = Bytes(tables + encoded.length)
      ..copy(tables, bytesOf(encoded), 0, encoded.length);
    // Where each text starts, and the end.
    final places = [
      tables,
      for (final (i, byte) in encoded.indexed)
        if (byte == 0) tables + i + 1,
    ];
    // Offsets until [_relocate] knows the address of the block.
    final start = arguments.length + 1;
    final environmentAt = (start + 1) * 8;
    for (var i = 0; i < start; i++) {
      bytes.set64(i * 8, places[i]);
    }
    for (var i = 0; i < environment.length; i++) {
      bytes.set64(environmentAt + i * 8, places[start + i]);
    }
    return ._(
      bytes,
      places.first,
      directory == null ? -1 : places[texts.length - 1],
      0,
      environmentAt,
      files: files,
      isDetached: isDetached,
    );
  }

  /// Turns the offsets in both tables into addresses. Nothing may allocate from
  /// here until the system has read them.
  int _relocate() {
    final base = addressOf(_bytes);
    for (final table in [_arguments, _environment]) {
      for (var at = table; _bytes.getInt64(at) != 0; at += 8) {
        _bytes.set64(at, _bytes.getInt64(at) + base);
      }
    }
    return addressOf(_bytes);
  }

  /// Starts the process and gives its number, or an error code.
  int _start() => isDarwin ? _spawn() : _fork();

  int _spawn() {
    const defaultSignals = 0x4;
    const signalMask = 0x8;
    const ownSession = 0x400;
    // Pointers to what the system allocates for the actions and for the
    // attributes, and then the number of the process.
    final settings = Bytes(32);
    final signals = Bytes(4)..set32(0, -1);
    final noSignals = Bytes(4);
    _posixSpawnFileActionsInit(addressOf(settings));
    _posixSpawnattrInit(addressOf(settings) + 8);
    _posixSpawnattrSetflags(
      addressOf(settings) + 8,
      defaultSignals | signalMask | (_isDetached ? ownSession : 0),
    );
    _posixSpawnattrSetsigdefault(addressOf(settings) + 8, addressOf(signals));
    _posixSpawnattrSetsigmask(addressOf(settings) + 8, addressOf(noSignals));
    if (_files case (final input, final output, final error)) {
      for (final (index, file) in [input, output, error].indexed) {
        _posixSpawnFileActionsAdddup2(addressOf(settings), file, index);
      }
    }
    if (_directory >= 0) {
      _posixSpawnFileActionsAddchdir(
        addressOf(settings),
        addressOf(_bytes) + _directory,
      );
    }
    final base = _relocate();
    final actions = addressOf(settings);
    final error = _posixSpawn(
      actions + 16,
      base + _program,
      actions,
      actions + 8,
      base + _arguments,
      base + _environment,
    );
    _posixSpawnFileActionsDestroy(addressOf(settings));
    _posixSpawnattrDestroy(addressOf(settings) + 8);
    return error != 0 ? -error : settings.getInt32(16);
  }

  int _fork() {
    const childSignal = 17;
    final (from, to) = makePipe();
    if (from < 0) return from;
    final failure = Bytes(8);
    final files = _files;
    final noSignals = Bytes(8);
    // The kernel's sigaction with the default handler.
    final standard = Bytes(32);
    final base = _relocate();
    final process = systemCall(_Call.clone, childSignal);
    if (process == 0) {
      // Only this thread exists here, so that nothing may allocate.
      var result = 0;
      for (var signal = 1; signal < 32; signal++) {
        systemCall(_Call.setAction, signal, addressOf(standard), 0, 8);
      }
      systemCall(_Call.setMask, 2, addressOf(noSignals), 0, 8);
      if (_isDetached) systemCall(_Call.makeSession);
      if (files != null) {
        result = systemCall(_Call.duplicate, files.$1, 0);
        if (result >= 0) result = systemCall(_Call.duplicate, files.$2, 1);
        if (result >= 0) result = systemCall(_Call.duplicate, files.$3, 2);
      }
      if (result >= 0 && _directory >= 0) {
        result = systemCall(_Call.changeDirectory, base + _directory);
      }
      if (result >= 0) {
        result = systemCall(
          _Call.execute,
          base + _program,
          base + _arguments,
          base + _environment,
        );
      }
      failure.set64(0, result);
      systemCall(_Call.write, to, addressOf(failure), 8);
      systemCall(_Call.exitAll, 127);
    }
    closeFile(to);
    if (process < 0) {
      closeFile(from);
      return process;
    }
    // The pipe closes without a word once the program runs.
    final count = readFile(from, failure, 0, 8);
    closeFile(from);
    if (count < 8) return process;
    waitForProcess(process);
    return failure.getInt64(0);
  }
}

/// Waits until [process] is over and gives what it ended with: its status, or
/// the negated number of the signal that ended it.
int waitForProcess(int process) {
  if (isWindows) return _waitForWindowsProcess(process);
  final status = Bytes(4);
  final result = _retried(
    () => isDarwin
        ? _checked(_waitpid(process, addressOf(status), 0))
        : systemCall(_Call.waitForProcess, process, addressOf(status)),
  );
  if (result < 0) return result;
  final value = status.getInt32(0);
  final signal = value & 0x7f;
  return signal == 0 ? value >> 8 & 0xff : -signal;
}

/// A descriptor that can be read once [process] is over, or an error code if
/// it is already.
int openProcess(int process) {
  if (isWindows) return _openWindowsProcess(process);
  if (!isDarwin) return systemCall(_Call.openProcess, process);
  const onExit = 0x80000000;
  return _openFilter(process, _processFilter, onExit);
}

/// A kqueue for one event. A queue can itself be waited for.
int _openFilter(int id, int filter, [int filterFlags = 0]) {
  final queue = _checked(_kqueue());
  if (queue < 0) return queue;
  final change = Bytes(_filterSize);
  _setFilter(change, 0, id, filter, isAdded: true, filterFlags: filterFlags);
  if (_kevent(queue, addressOf(change), 1, 0, 0, 0, 0) >= 0) return queue;
  final error = _checked(-1);
  closeFile(queue);
  return error;
}

/// The least and the most bytes of memory that the process has used so far, as
/// the system counts them: now and at the peak.
(int, int) processMemory() {
  if (isWindows) return _windowsMemory();
  if (isDarwin) {
    // The basic information about a task: sizes in memory and at the peak
    // follow the virtual size.
    const basic = 20;
    final information = Bytes(48);
    final count = Bytes(4)..set32(0, 12);
    _taskInfo(_ownTask, basic, addressOf(information), addressOf(count));
    return (information.getInt64(8), information.getInt64(16));
  }
  final (bytes, length) = readSystemFile('/proc/self/status')!;
  final text = textOf(bytes, 0, length);
  int size(String name) =>
      int.parse(text.split('$name:')[1].trimLeft().split(' ').first);
  return (size('VmRSS') * 1024, size('VmHWM') * 1024);
}
