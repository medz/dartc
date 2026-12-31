part of 'internal.dart';

/// Another isolate, or this one, as those see it who have its control port.
final class Isolate {
  static const int immediate = 0;
  static const int beforeNextEvent = 1;

  final SendPort controlPort;
  final Capability? pauseCapability;
  final Capability? terminateCapability;

  /// What the isolate was called when it was started.
  final String? debugName;

  new(this.controlPort, {this.pauseCapability, this.terminateCapability})
    : debugName = null;

  /// The isolate with the [mailbox] and the right to control it.
  new _(int mailbox, this.debugName)
    : controlPort = _SendPort(mailbox, controlNumberOf(mailbox)),
      pauseCapability = _Capability._(mailbox, lifeOf(mailbox)),
      terminateCapability = _Capability._(mailbox, lifeOf(mailbox) + 1);

  static Isolate get current => _Life.current.isolate;

  static Future<Uri?> get packageConfig async => packageConfigSync;
  static Uri? get packageConfigSync => _packageConfig;

  static Future<Uri?> resolvePackageUri(Uri packageUri) async =>
      resolvePackageUriSync(packageUri);
  static Uri? resolvePackageUriSync(Uri packageUri) =>
      _resolvePackageUri(packageUri);

  static Future<R> run<R>(
    FutureOr<R> Function() computation, {
    String? debugName,
  }) {
    final result = Completer<R>();
    final port = _RawReceivePort();
    port._handler = (outcome) {
      port.close();
      switch (outcome) {
        case _Result(:final value):
          result.complete(value as R);
        case AsyncError(:final error, :final stackTrace):
          result.completeError(error, stackTrace);
        case [final String error, final String trace]:
          final remote = RemoteError(error, trace);
          result.completeError(remote, remote.stackTrace);
        default:
          result.completeError(
            RemoteError('The computation ended without a result', ''),
            StackTrace.empty,
          );
      }
    };
    spawn(
      _compute,
      (computation, port.sendPort),
      onError: port.sendPort,
      onExit: port.sendPort,
      debugName: debugName,
    ).then<void>(
      (_) {},
      onError: (Object error, StackTrace trace) {
        port.close();
        result.completeError(error, trace);
      },
    );
    return result.future;
  }

  static Future<Isolate> spawn<T>(
    void Function(T message) entryPoint,
    T message, {
    bool paused = false,
    bool errorsAreFatal = true,
    SendPort? onExit,
    SendPort? onError,
    String? debugName,
  }) async {
    final start = _Parcel(
      _Start(
        () => entryPoint(message),
        isPaused: paused,
        errorsAreFatal: errorsAreFatal,
        onExit: onExit,
        onError: onError,
        name: debugName,
      ),
    );
    final mailbox = makeMailbox(_refuse);
    // Another one can have the mailbox as soon as this has ended.
    final isolate = Isolate._(mailbox, debugName);
    start.send(mailbox, controlNumberOf(mailbox));
    if (servesHandles()) joinThread();
    if (!startIsolate(mailbox)) {
      throw IsolateSpawnException('The system gives no thread');
    }
    return isolate;
  }

  /// A compiled program has no compiler for another one.
  static Future<Isolate> spawnUri(
    Uri uri,
    List<String> args,
    dynamic message, {
    bool paused = false,
    SendPort? onExit,
    SendPort? onError,
    bool errorsAreFatal = true,
    bool? checked,
    Map<String, String>? environment,
    @Deprecated('The packages/ dir is not supported in Dart 2')
    Uri? packageRoot,
    Uri? packageConfig,
    bool automaticPackageResolution = false,
    String? debugName,
  }) async => throw IsolateSpawnException('A compiled program cannot run $uri');

  void _tell(_Command command, [Object? first, Object? second]) =>
      controlPort.send((command, first, second));

  Capability pause([Capability? resumeCapability]) {
    final resume = resumeCapability ?? Capability();
    _tell(.pause, pauseCapability, resume);
    return resume;
  }

  void resume(Capability resumeCapability) => _tell(.resume, resumeCapability);

  void addOnExitListener(SendPort responsePort, {Object? response}) =>
      _tell(.addExitListener, responsePort, _simple(response));

  void removeOnExitListener(SendPort responsePort) =>
      _tell(.removeExitListener, responsePort);

  void setErrorsFatal(bool errorsAreFatal) =>
      _tell(.setErrorsFatal, terminateCapability, errorsAreFatal);

  void kill({int priority = beforeNextEvent}) {
    _tell(.kill, terminateCapability);
    if (priority == immediate) _interrupt();
  }

  /// Has the isolate obey now, and not only once its code returns.
  void _interrupt() {
    final port = controlPort;
    if (port is! _SendPort) return;
    final _SendPort(_mailbox: box, _id: id) = port;
    if (terminateCapability != _Capability._(box, ~id + 1)) return;
    if (box == mailbox && id == controlNumberOf(box)) _obeyNow();
    interruptIsolate(box, ~id);
  }

  void ping(
    SendPort responsePort, {
    Object? response,
    int priority = immediate,
  }) => _tell(.ping, responsePort, _simple(response));

  void addErrorListener(SendPort port) => _tell(.addErrorListener, port);

  void removeErrorListener(SendPort port) => _tell(.removeErrorListener, port);

  Stream<dynamic> get errors {
    RawReceivePort? port;
    late final StreamController<dynamic> controller;
    controller = StreamController.broadcast(
      sync: true,
      onListen: () {
        final opened = port = _RawReceivePort((message) {
          final [error as String, trace as String] = message as List<Object?>;
          final remote = RemoteError(error, trace);
          controller.addError(remote, remote.stackTrace);
        });
        addErrorListener(opened.sendPort);
      },
      onCancel: () {
        removeErrorListener(port!.sendPort);
        port!.close();
      },
    );
    return controller.stream;
  }

  static Never exit([SendPort? finalMessagePort, Object? message]) {
    if (finalMessagePort case _SendPort(:final _mailbox, :final _id)) {
      final parcel = _Parcel(message, isLast: true);
      _tellLeaving();
      parcel.send(_mailbox, _id);
    } else {
      finalMessagePort?.send(message);
    }
    _Life.current.end('exit');
  }
}

/// Gives [response] if also an isolate with other code could get it, as the
/// documentation of [Isolate.ping] asks for. A list, set or map counts as what
/// it holds, whatever its class.
Object? _simple(Object? response) {
  final seen = Set<Object>.identity(), left = [response];
  while (left.isNotEmpty) {
    switch (left.removeLast()) {
      case null || bool() || num() || String() || Type():
      case _SendPort() || _Capability() || _Transferable():
        break;
      case final Iterable<Object?> all && (List() || Set()):
        if (seen.add(all)) left.addAll(all);
      case final Map<Object?, Object?> map:
        if (seen.add(map)) {
          left
            ..addAll(map.keys)
            ..addAll(map.values);
        }
      case final other:
        throw ArgumentError.value(other, 'response', 'Not a simple value');
    }
  }
  return response;
}

/// What [Isolate.run] gets if all went well.
final class _Result(final Object? value);

/// Runs a computation and sends its outcome as the last thing.
Future<void> _compute((FutureOr<Object?> Function(), SendPort) work) async {
  final (computation, port) = work;
  final Object outcome;
  try {
    outcome = _Result(await computation());
  } catch (error, trace) {
    Isolate.exit(port, AsyncError(error, trace));
  }
  Isolate.exit(port, outcome);
}
