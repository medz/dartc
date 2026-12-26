part of 'io.dart';

/// A signal of POSIX. The [signalNumber] is that of Linux on all systems.
interface class const ProcessSignal._(
  final int signalNumber,
  final String name,

  /// The number on macOS.
  final int _macNumber,
) {
  static const sighup = ProcessSignal._(1, 'SIGHUP', 1);
  static const sigint = ProcessSignal._(2, 'SIGINT', 2);
  static const sigquit = ProcessSignal._(3, 'SIGQUIT', 3);
  static const sigill = ProcessSignal._(4, 'SIGILL', 4);
  static const sigtrap = ProcessSignal._(5, 'SIGTRAP', 5);
  static const sigabrt = ProcessSignal._(6, 'SIGABRT', 6);
  static const sigbus = ProcessSignal._(7, 'SIGBUS', 10);
  static const sigfpe = ProcessSignal._(8, 'SIGFPE', 8);
  static const sigkill = ProcessSignal._(9, 'SIGKILL', 9);
  static const sigusr1 = ProcessSignal._(10, 'SIGUSR1', 30);
  static const sigsegv = ProcessSignal._(11, 'SIGSEGV', 11);
  static const sigusr2 = ProcessSignal._(12, 'SIGUSR2', 31);
  static const sigpipe = ProcessSignal._(13, 'SIGPIPE', 13);
  static const sigalrm = ProcessSignal._(14, 'SIGALRM', 14);
  static const sigterm = ProcessSignal._(15, 'SIGTERM', 15);
  static const sigchld = ProcessSignal._(17, 'SIGCHLD', 20);
  static const sigcont = ProcessSignal._(18, 'SIGCONT', 19);
  static const sigstop = ProcessSignal._(19, 'SIGSTOP', 17);
  static const sigtstp = ProcessSignal._(20, 'SIGTSTP', 18);
  static const sigttin = ProcessSignal._(21, 'SIGTTIN', 21);
  static const sigttou = ProcessSignal._(22, 'SIGTTOU', 22);
  static const sigurg = ProcessSignal._(23, 'SIGURG', 16);
  static const sigxcpu = ProcessSignal._(24, 'SIGXCPU', 24);
  static const sigxfsz = ProcessSignal._(25, 'SIGXFSZ', 25);
  static const sigvtalrm = ProcessSignal._(26, 'SIGVTALRM', 26);
  static const sigprof = ProcessSignal._(27, 'SIGPROF', 27);
  static const sigwinch = ProcessSignal._(28, 'SIGWINCH', 28);
  static const sigpoll = ProcessSignal._(29, 'SIGPOLL', 23);
  static const sigsys = ProcessSignal._(31, 'SIGSYS', 12);

  int get _systemNumber => system.isDarwin ? _macNumber : signalNumber;

  /// The arrivals of this signal, which no longer has its usual effect while
  /// someone listens. Only SIGHUP, SIGINT, SIGTERM, SIGUSR1, SIGUSR2 and
  /// SIGWINCH can be watched.
  Stream<ProcessSignal> watch() {
    if (!const [
      sighup,
      sigint,
      sigterm,
      sigusr1,
      sigusr2,
      sigwinch,
    ].contains(this)) {
      throw SignalException('Listening for signal $this is not supported');
    }
    return _Signals(this);
  }

  @override
  String toString() => name;
}

/// The arrivals of a signal. Each listener waits for it on its own.
final class _Signals(final ProcessSignal _signal)
    extends Stream<ProcessSignal> {
  @override
  bool get isBroadcast => true;

  @override
  StreamSubscription<ProcessSignal> listen(
    void Function(ProcessSignal)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _SignalWatcher(_signal)._arrivals.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
}

final class _SignalWatcher._(super.file, final ProcessSignal _signal)
    extends Watcher {
  late final _arrivals = StreamController<ProcessSignal>(
    onListen: _start,
    onCancel: _stop,
  );

  factory(ProcessSignal signal) =>
      _SignalWatcher._(openSignal(signal._systemNumber), signal);

  void _start() {
    if (file >= 0) return watch(forReading: true, forWriting: false);
    _arrivals.addError(
      SignalException('Failed to listen for $_signal', _osError(-file)),
    );
  }

  void _stop() {
    if (file < 0) return;
    unwatch();
    closeSignal(file);
  }

  @override
  void onReadable() {
    for (var left = readSignal(file); left > 0; left--) {
      _arrivals.add(_signal);
    }
  }

  @override
  void onWritable() {}
}

/// A signal cannot be watched.
class const SignalException(final String message, [final dynamic osError])
    implements IOException {
  @override
  String toString() =>
      _describe('SignalException', message, null) +
      (osError == null ? '' : ' ($osError)');
}
