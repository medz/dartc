part of 'io.dart';

/// Ends the program at once with [code]. Nothing that waits runs any more.
Never exit(int code) => switch (IOOverrides.current) {
  null => exitProgram(code),
  final overrides => overrides.exit(code),
};

/// What the program ends with once nothing is left to do.
int get exitCode => exitStatus;
set exitCode(int code) => exitStatus = code;

/// Stops everything for [duration].
void sleep(Duration duration) {
  final nanoseconds = duration.inMicroseconds * 1000;
  if (nanoseconds < 0) {
    throw ArgumentError.value(duration, 'duration', 'Is negative');
  }
  final end = monotonicNanoseconds() + nanoseconds;
  // A signal wakes the program early.
  for (var left = nanoseconds; left > 0;) {
    system.sleep(left);
    left = end - monotonicNanoseconds();
  }
}

/// The number of this process.
int get pid => processId();

/// What the system knows about this process.
abstract final class ProcessInfo() {
  /// The bytes of memory that it has now.
  static int get currentRss => processMemory().$1;

  /// The most that it had so far.
  static int get maxRss => processMemory().$2;
}

/// How a process is connected to the program that starts it.
final class const ProcessStartMode._(final String _name) {
  /// Through pipes for its standard streams.
  static const normal = ProcessStartMode._('normal');

  /// It shares the standard streams of the program.
  static const inheritStdio = ProcessStartMode._('inheritStdio');

  /// Not at all.
  static const detached = ProcessStartMode._('detached');

  /// Through pipes, but it goes on when the program ends.
  static const detachedWithStdio = ProcessStartMode._('detachedWithStdio');

  static List<ProcessStartMode> get values => const [
    normal,
    inheritStdio,
    detached,
    detachedWithStdio,
  ];

  @override
  String toString() => _name;
}

/// A program that this one started.
abstract interface class Process() {
  /// The status with which the process ends, or the negated number of the
  /// signal that ends it. Its output may still be under way then.
  Future<int> get exitCode;

  Stream<List<int>> get stdout;
  Stream<List<int>> get stderr;
  IOSink get stdin;
  int get pid;

  /// Sends [signal]. False if the process is over.
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]);

  /// Starts [executable]. Without a slash, its name is looked up in `PATH`.
  static Future<Process> start(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
    bool includeParentEnvironment = true,
    bool runInShell = false,
    ProcessStartMode mode = ProcessStartMode.normal,
  }) => _later(
    () => _Child(
      _launch(
        executable,
        arguments,
        workingDirectory,
        environment,
        includeParentEnvironment,
        runInShell,
        mode,
      ),
      mode,
    ),
  );

  /// Starts [executable] and collects its output until it is over. Without an
  /// encoding, the output stays bytes.
  static Future<ProcessResult> run(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
    bool includeParentEnvironment = true,
    bool runInShell = false,
    Encoding? stdoutEncoding = systemEncoding,
    Encoding? stderrEncoding = systemEncoding,
  }) async {
    final process = await start(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      environment: environment,
      includeParentEnvironment: includeParentEnvironment,
      runInShell: runInShell,
    );
    process.stdin.close().ignore();
    Future<Uint8List> collect(Stream<List<int>> stream) async {
      final bytes = BytesBuilder(copy: false);
      await stream.forEach(bytes.add);
      return bytes.takeBytes();
    }

    final (output, error, status) = await (
      collect(process.stdout),
      collect(process.stderr),
      process.exitCode,
    ).wait;
    return ProcessResult(
      process.pid,
      status,
      _decodedBy(stdoutEncoding, output),
      _decodedBy(stderrEncoding, error),
    );
  }

  /// As [run], but nothing else happens until the process is over.
  static ProcessResult runSync(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
    bool includeParentEnvironment = true,
    bool runInShell = false,
    Encoding? stdoutEncoding = systemEncoding,
    Encoding? stderrEncoding = systemEncoding,
  }) {
    final started = _launch(
      executable,
      arguments,
      workingDirectory,
      environment,
      includeParentEnvironment,
      runInShell,
      ProcessStartMode.normal,
    );
    final (input, output, error) = started.files!;
    closeFile(input);
    final (outputBytes, errorBytes) = readBoth(output, error);
    final status = waitForProcess(started.pid);
    return ProcessResult(
      started.pid,
      status,
      _decodedBy(stdoutEncoding, listOf(outputBytes.$1, outputBytes.$2)),
      _decodedBy(stderrEncoding, listOf(errorBytes.$1, errorBytes.$2)),
    );
  }

  /// Sends [signal] to any process. False if that fails.
  static bool killPid(
    int pid, [
    ProcessSignal signal = ProcessSignal.sigterm,
  ]) => sendSignal(pid, signal._systemNumber) == 0;
}

Object _decodedBy(Encoding? encoding, Object bytes) =>
    encoding == null ? bytes : encoding.decode(bytes as Uint8List);

/// The number of a new process, and our ends of the pipes to its standard
/// input, output and errors.
typedef _Started = ({int pid, (int, int, int)? files});

/// The program that [name] stands for in a process with [environment]. The
/// documentation says that macOS looks at our `PATH` alone.
String? _find(
  String name,
  Map<String, String>? environment, {
  required bool includesOurs,
}) {
  final own = system.isDarwin || includesOurs
      ? system.environment['PATH']
      : null;
  final given = system.isDarwin ? null : environment?['PATH'];
  return findProgram(name, given ?? own);
}

_Started _launch(
  String executable,
  List<String> arguments,
  String? directory,
  Map<String, String>? environment,
  bool includesOurs,
  bool runsInShell,
  ProcessStartMode mode,
) {
  Never fail(int code) =>
      throw ProcessException(executable, arguments, errorMessage(code), code);
  final program = runsInShell
      ? executable
      : _find(executable, environment, includesOurs: includesOurs);
  if (program == null) fail(ErrorCode.noFile);

  final hasPipes =
      identical(mode, ProcessStartMode.normal) ||
      identical(mode, ProcessStartMode.detachedWithStdio);
  final opened = <int>[];
  // What failed to open closes the others.
  int open(int file) {
    if (file < 0) {
      opened.forEach(closeFile);
      fail(-file);
    }
    opened.add(file);
    return file;
  }

  (int, int) pipe({bool givesReader = false, bool givesWriter = false}) {
    final (from, to) = makePipe(
      givesReader: givesReader,
      givesWriter: givesWriter,
    );
    return (open(from), open(to));
  }

  (int, int, int)? theirs;
  (int, int, int)? ours;
  if (hasPipes) {
    final (input, toInput) = pipe(givesReader: true);
    final (fromOutput, output) = pipe(givesWriter: true);
    final (fromError, error) = pipe(givesWriter: true);
    theirs = (input, output, error);
    ours = (toInput, fromOutput, fromError);
  } else if (identical(mode, ProcessStartMode.detached)) {
    final nothing = open(
      openFile(
        toCString(system.isWindows ? 'NUL' : '/dev/null'),
        OpenFlags.readWrite,
      ),
    );
    theirs = (nothing, nothing, nothing);
  }
  final process = startProcess(
    program: program,
    arguments: arguments,
    variables: includesOurs && environment == null
        ? null
        : {if (includesOurs) ...system.environment, ...?environment},
    directory: directory,
    files: theirs,
    isDetached:
        !identical(mode, ProcessStartMode.normal) &&
        !identical(mode, ProcessStartMode.inheritStdio),
    runsInShell: runsInShell,
  );
  if (process < 0) {
    opened.forEach(closeFile);
    fail(-process);
  }
  if (theirs case (final input, final output, final error)) {
    for (final file in {input, output, error}) {
      closeFile(file);
    }
  }
  return (pid: process, files: ours);
}

final class _Child(final _Started _started, final ProcessStartMode _mode)
    implements Process {
  /// Detached processes get their end noticed too, so that nothing of them
  /// remains, but the program does not wait for it.
  late final _end = _End(_started.pid, isAwaited: !_isDetached);

  this {
    if (_started.files case (final input, final output, final error)) {
      for (final file in [input, output, error]) {
        setNonBlocking(file, isNonBlocking: true);
      }
    }
    _end.start();
  }

  bool get _isDetached =>
      identical(_mode, ProcessStartMode.detached) ||
      identical(_mode, ProcessStartMode.detachedWithStdio);

  @override
  int get pid => _started.pid;

  (int, int, int) get _files =>
      _started.files ??
      (throw StateError('The process has no pipes to this program'));

  static IOSink _writing(int file) =>
      _IOSink(_Output(() => Future.value(file), ''), systemEncoding);

  @override
  late final IOSink stdin = _writing(_files.$1);
  @override
  late final Stream<List<int>> stdout = _Input(_files.$2, '').stream;
  @override
  late final Stream<List<int>> stderr = _Input(_files.$3, '').stream;

  @override
  Future<int> get exitCode => _isDetached
      ? throw StateError('The process is detached')
      : _end.status.future;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) =>
      !_end.status.isCompleted && Process.killPid(pid, signal);
}

/// Waits for the end of the process [_process].
final class _End(final int _process, {required final bool isAwaited})
    extends Watcher {
  this : super(openProcess(_process));

  final status = Completer<int>();

  @override
  bool get keepsRunning => isAwaited;

  void start() {
    // Without a descriptor, the process is over already.
    file < 0 ? Timer.run(_finish) : watch(forReading: true, forWriting: false);
  }

  void _finish() => status.complete(waitForProcess(_process));

  @override
  void onReadable() {
    close();
    _finish();
  }

  @override
  void onWritable() {}
}

/// A process with the output that [Process.run] collected.
final class ProcessResult(
  final int pid,

  /// As [Process.exitCode].
  final int exitCode,

  /// A String, or a Uint8List if there was no encoding.
  final dynamic stdout,
  final dynamic stderr,
);

/// A process cannot be started.
class const ProcessException(
  final String executable,
  final List<String> arguments, [

  /// What the system says, or an empty text.
  final String message = '',

  /// The error number of the system, or 0.
  final int errorCode = 0,
]) implements IOException {
  @override
  String toString() =>
      '${_describe('ProcessException', message, null)}\n'
      '  Command: ${[executable, ...arguments].join(' ')}';
}
