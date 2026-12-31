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

  /// The first [_LastWord] for those who listen to the end, or 0.
  static var _lastWords = 0;

  /// The first [_LastWord] for those who listen to errors, or 0. It tells of the
  /// one error that leaves no way to tell of it.
  static var _errorWords = 0;

  /// The first isolate finds out about itself when it is asked.
  static _Life get current => _known ??= _Life._(true, 'main');

  this {
    onControl = (message) {
      _obeys = true;
      _obey(_open(message));
      _obeys = false;
    };
    afterEvent = takeControls;
    onUndelivered = _refuse;
    onUncaughtError = _uncaught;
  }

  late final isolate = Isolate._(mailbox, _name);

  /// Whether a command is read or obeyed, which code that looks for one must not
  /// do again: it could be the one that it waits for.
  static var _obeys = false;

  final _pauses = <Object?>{};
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
        final others = _LastWord.without(_lastWords, first as _SendPort);
        _lastWords = _Parcel(second).keep(first, others);
      case .removeExitListener:
        _lastWords = _LastWord.without(_lastWords, first as _SendPort);
      case .addErrorListener:
        _addErrorListener(first as _SendPort);
      case .removeErrorListener:
        _errorWords = _LastWord.without(_errorWords, first as _SendPort);
    }
  }

  static void _addErrorListener(_SendPort port) =>
      _errorWords = _Parcel(const ['Stack exhausted', ''])
          .keep(port, _LastWord.without(_errorWords, port));

  bool _uncaught(Object error, StackTrace trace) {
    if (_errorWords != 0 || !_isMain) {
      final text = _textOf(error), stack = _textOf(trace);
      if (_errorWords == 0) {
        writeErrorText('Unhandled exception:\n$text\n$stack\n');
      }
      for (var word = _errorWords; word != 0; word = _LastWord.next(word)) {
        _LastWord.portOf(word).send([text, stack]);
      }
    }
    if (!_errorsAreFatal) return true;
    if (_isMain) return false;
    end();
  }

  static String _textOf(Object value) {
    try {
      return '$value';
    } catch (_) {
      return 'No text, since toString threw';
    }
  }

  void _begin(_Start start) {
    _errorsAreFatal = start.errorsAreFatal;
    if (start.onExit case final _SendPort port?) {
      _lastWords = _Parcel(null).keep(port, 0);
    }
    if (start.onError case final _SendPort port?) _addErrorListener(port);
    if (start.isPaused) {
      _pauses.add(isolate.pauseCapability);
      awaitControls(() => _pauses.isEmpty);
    }
    _obeys = false;
    Zone.root.runGuarded(start.body);
  }

  /// Ends the isolate, of which no more code runs. Its files are closed before
  /// others hear of the end. The first isolate takes the program with it, which
  /// has then failed and names what [by] ended it, but a library leaves the
  /// process to its host.
  Never end([String by = 'kill']) {
    _tellLeaving();
    if (isLibrary || !_isMain) closeOpenFiles();
    _LastWord.sendAll(_lastWords);
    if (!isLibrary && _isMain) {
      writeErrorText('isolate terminated by Isolate.$by\n');
      exitProgram(255);
    }
    _LastWord.free(_lastWords);
    _LastWord.free(_errorWords);
    closeMailbox();
    if (isLibrary && !_isMain) leaveTrampolines();
    if (isLibrary && _isMain) _leaveLibrary();
    endIsolate();
  }
}

/// Obeys the commands up to the one that ends the isolate, which has come. If
/// others can interrupt it, the compiler has code look for that and call this:
/// that of the program, and that of the libraries which iterates.
void _obeyNow() {
  if (_Life._obeys) return;
  awaitControls(() => false);
  _Life.current.end();
}

/// Whether the isolate that C enters has ended. It keeps its memory until the
/// library is unloaded, since frames of C can lie between those of Dart.
var _hasEnded = false;

/// Takes the place of a result for what called code of an isolate that ended.
final class const _End();

/// Leaves the frames of Dart up to the function that C entered. If the program
/// has this, each such function asks [_isOver] first, and each function that a
/// throw or a call of C leads back to calls [_leaveIfOver].
Never _leaveLibrary() {
  _hasEnded = true;
  throw const _End();
}

// ignore: unused_element
bool _isOver() => _hasEnded;

// ignore: unused_element
void _leaveIfOver() {
  if (_hasEnded) throw const _End();
}

/// Ends what a thread of the host has open in a library, or what the library
/// has if it is unloaded. The [last] one ends what all isolates share too. The
/// compiler calls this.
// ignore: unused_element
void _endHost(int last) {
  if (!_hasEnded) {
    closeOpenFiles();
    _LastWord.sendAll(_Life._lastWords);
    _LastWord.free(_Life._lastWords);
    _LastWord.free(_Life._errorWords);
    onUndelivered ??= _refuse;
    closeRootMailbox();
  }
  leaveTrampolines();
  if (last == 0) return;
  freeMailboxes();
  freeTrampolines();
}

/// Has the calls of a library wait for the thread of this worker before they
/// return. What it still does takes no longer than a moment. It has to call this
/// before anyone hears of its end.
void _tellLeaving() {
  if (!isLibrary || currentIsolate() == 0) return;
  // Of the isolate and of what all share, in library_isolates.dart.
  const recordPlace = 64, isLeaving = 8, workersLeaving = 88;
  final record = loadInt64(currentIsolate() + recordPlace);
  if (record == 0 || loadInt64(record + isLeaving) != 0) return;
  store64(record + isLeaving, 1);
  final place = sharedWord() + workersLeaving;
  while (true) {
    final count = loadInt64(place);
    if (compareExchange(place, count, count + 1) == count) return;
  }
}

/// All that the thread of a new isolate does. Its first message waits in
/// [mailbox]. The compiler calls this.
// ignore: unused_element
void _runIsolate(int mailbox) {
  if (servesHandles()) joinThread();
  onControl = (message) {
    _Life._obeys = true;
    final start = _open(message) as _Start;
    (_Life._known = _Life._(false, start.name))._begin(start);
  };
  onUndelivered = _refuse;
  adoptMailbox(mailbox, () => _Life._known != null);
  runEventLoop();
  _Life.current.end();
}

/// Runs in place of all code of an isolate that has exhausted its stack.
// ignore: unused_element
void _abandonIsolate(int mailbox) {
  closeOpenFiles();
  _LastWord.sendAll(_Life._errorWords);
  _LastWord.sendAll(_Life._lastWords);
  abandonMailbox(mailbox);
}
