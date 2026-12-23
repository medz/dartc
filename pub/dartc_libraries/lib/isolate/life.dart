part of 'internal.dart';

/// What others ask of an isolate through its control port.
enum _Command() {
  pause,
  resume,
  kill,
  ping,
  setErrorsFatal,
  addExitListener,
  removeExitListener,
  addErrorListener,
  removeErrorListener,
}

/// The first message for a new isolate.
final class _Start(
  final void Function() body, {
  required final bool isPaused,
  required final bool errorsAreFatal,
  required final SendPort? onExit,
  required final SendPort? onError,
  required final String? name,
});

/// The state of the isolate that runs this code.
final class _Life._(
  /// Whether the program ends with this.
  final bool _isMain,
  final String? _name,
) {
  static _Life? _known;

  /// The first [_LastWord], or 0.
  static var _lastWords = 0;

  /// The first isolate finds out about itself when it is asked.
  static _Life get current => _known ??= _Life._(true, 'main');

  this {
    onControl = (message) => _obey(_open(message));
    onUndelivered = _refuse;
    onUncaughtError = _uncaught;
  }

  late final isolate = Isolate._(mailbox, _name);

  final _pauses = <Object?>{};
  final _errorListeners = <Object?>{};
  var _errorsAreFatal = true;

  void _obey(Object? message) {
    final (_Command command, first, second) =
        message as (_Command, Object?, Object?);
    switch (command) {
      case .pause:
        if (first != isolate.pauseCapability || !_pauses.add(second)) return;
        // Else this runs while it waits already.
        if (_pauses.length == 1) awaitControls(() => _pauses.isEmpty);
      case .resume:
        _pauses.remove(first);
      case .kill:
        if (first == isolate.terminateCapability) end();
      case .ping:
        (first as SendPort).send(second);
      case .setErrorsFatal:
        if (first == isolate.terminateCapability) {
          _errorsAreFatal = second as bool;
        }
      case .addExitListener:
        _removeLastWord(first as _SendPort);
        _lastWords = _Parcel(second).keep(first, _lastWords);
      case .removeExitListener:
        _removeLastWord(first as _SendPort);
      case .addErrorListener:
        _errorListeners.add(first);
      case .removeErrorListener:
        _errorListeners.remove(first);
    }
  }

  void _removeLastWord(_SendPort port) {
    var before = 0;
    for (var word = _lastWords; word != 0; word = _LastWord.next(word)) {
      if (port == _LastWord.portOf(word)) {
        final next = _LastWord.next(word);
        before == 0 ? _lastWords = next : store64(before, next);
        return _LastWord.free(word);
      }
      before = word;
    }
  }

  static void _sayLastWords() {
    for (var word = _lastWords; word != 0; word = _LastWord.next(word)) {
      _LastWord.send(word);
    }
  }

  bool _uncaught(Object error, StackTrace trace) {
    if (_errorListeners.isNotEmpty) {
      final texts = [_textOf(error), '$trace'];
      for (final port in _errorListeners) {
        (port as SendPort).send(texts);
      }
    } else if (!_isMain) {
      writeErrorText('Unhandled exception:\n${_textOf(error)}\n$trace\n');
    }
    if (!_errorsAreFatal) return true;
    if (_isMain) return false;
    end();
  }

  static String _textOf(Object error) {
    try {
      return '$error';
    } catch (_) {
      return 'An error without a text';
    }
  }

  void _begin(_Start start) {
    _errorsAreFatal = start.errorsAreFatal;
    if (start.onExit case final _SendPort port?) {
      _lastWords = _Parcel(null).keep(port, 0);
    }
    if (start.onError case final port?) _errorListeners.add(port);
    if (start.isPaused) {
      _pauses.add(isolate.pauseCapability);
      awaitControls(() => _pauses.isEmpty);
    }
    Zone.root.runGuarded(start.body);
  }

  /// Ends the isolate, of which no more code runs.
  Never end() {
    _sayLastWords();
    if (_isMain) exitProgram(exitStatus);
    closeMailbox();
    endIsolate();
  }
}

/// All that the thread of a new isolate does. Its first message waits in
/// [mailbox]. The compiler calls this.
// ignore: unused_element
void _runIsolate(int mailbox) {
  adoptMailbox(mailbox);
  if (servesHandles()) joinThread();
  onControl = (message) {
    final start = _open(message) as _Start;
    final life = _Life._known = _Life._(false, start.name);
    letProgramEnd();
    life._begin(start);
  };
  holdProgram();
  runEventLoop();
  _Life.current.end();
}

/// Runs in place of all code of an isolate that has exhausted its stack.
// ignore: unused_element
void _abandonIsolate(int mailbox) {
  _Life._sayLastWords();
  abandonMailbox(mailbox);
}
