// What a program knows of isolates.
import 'dart:_internal' show programFile;

@patch
final class Isolate {
  static final Isolate _current = _makeCurrent();

  static Isolate _makeCurrent() {
    final inbox = _Inbox.current;
    inbox.control = inbox.newPort();
    _share(inbox.address, inbox.control);
    return Isolate(
      _SendPortImpl(inbox.control, _groupOrigin),
      pauseCapability: Capability(),
      terminateCapability: Capability(),
    );
  }

  @patch
  static Isolate get current => _current;

  @patch
  String? get debugName => controlPort == _current.controlPort
      ? _isolateName
      : _nameOf((controlPort as _SendPortImpl)._number);

  @patch
  static Future<Uri?> get packageConfig => Future.value(packageConfigSync);

  @patch
  static Uri? get packageConfigSync => null;

  @patch
  static Future<Uri?> resolvePackageUri(Uri packageUri) =>
      Future.value(resolvePackageUriSync(packageUri));

  @patch
  static Uri? resolvePackageUriSync(Uri packageUri) =>
      packageUri.isScheme('package') ? null : packageUri;

  @patch
  static Future<Isolate> spawn<T>(
    void entryPoint(T message),
    T message, {
    bool paused = false,
    bool errorsAreFatal = true,
    SendPort? onExit,
    SendPort? onError,
    String? debugName,
  }) async {
    final ready = RawReceivePort(null, 'Isolate.spawn ready');
    try {
      _spawn(ready.sendPort as _SendPortImpl, entryPoint, message, debugName, [
        paused,
        errorsAreFatal,
        onExit,
        onError,
      ]);
      return await _spawnCommon(ready);
    } catch (error) {
      ready.close();
      rethrow;
    }
  }

  @patch
  static Future<Isolate> spawnUri(
    Uri uri,
    List<String> args,
    message, {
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
  }) async {
    if (environment != null) throw UnimplementedError('environment');
    if (automaticPackageResolution &&
        (packageRoot != null || packageConfig != null)) {
      final option = packageRoot != null ? 'packageRoot' : 'packageConfig';
      throw ArgumentError(
        'Cannot simultaneously request automaticPackageResolution and specify a $option.',
      );
    }
    if (packageRoot != null && packageConfig != null) {
      throw ArgumentError(
        'Cannot simultaneously specify a packageRoot and a packageConfig.',
      );
    }
    final target = Uri.file(programFile() ?? '').resolveUri(uri);
    throw _unableToSpawn(
      'dartc cannot start an isolate from the external URI $target.',
    );
  }

  @patch
  void _pause(Capability resumeCapability) => _sendControl(controlPort, [
    _pauseMessage,
    pauseCapability,
    resumeCapability,
  ]);

  @patch
  void resume(Capability resumeCapability) => _sendControl(controlPort, [
    _resumeMessage,
    pauseCapability,
    resumeCapability,
  ]);

  @patch
  void addOnExitListener(SendPort responsePort, {Object? response}) =>
      _sendControl(controlPort, [_addExitMessage, responsePort, response]);

  @patch
  void removeOnExitListener(SendPort responsePort) =>
      _sendControl(controlPort, [_removeExitMessage, responsePort]);

  @patch
  void setErrorsFatal(bool errorsAreFatal) => _sendControl(controlPort, [
    _fatalMessage,
    terminateCapability,
    errorsAreFatal,
  ]);

  @patch
  void kill({int priority = beforeNextEvent}) {
    final message = [_killMessage, terminateCapability, priority];
    final port = controlPort;
    if (priority == immediate && port is _SendPortImpl) {
      port._prepare(message, interrupt: true)();
    } else {
      port.send(message);
    }
  }

  @patch
  void ping(
    SendPort responsePort, {
    Object? response,
    int priority = immediate,
  }) => _sendControl(controlPort, [
    _pingMessage,
    responsePort,
    priority,
    response,
  ]);

  @patch
  void addErrorListener(SendPort port) =>
      _sendControl(controlPort, [_addErrorMessage, port]);

  @patch
  void removeErrorListener(SendPort port) =>
      _sendControl(controlPort, [_removeErrorMessage, port]);

  @patch
  static Never exit([SendPort? finalMessagePort, Object? message]) {
    if (finalMessagePort != null) {
      // A message that cannot be sent throws before anything changes, and the
      // isolate goes on, as officially.
      final send = finalMessagePort is _SendPortImpl
          ? finalMessagePort._prepare(message)
          : () => finalMessagePort.send(message);
      // As officially, its ports are gone before the message goes, so C
      // cannot post to them once it is there.
      _unshare(_Inbox.current.address);
      send();
    }
    _terminate('Isolate.exit');
  }
}
