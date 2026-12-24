part of 'system.dart';

/// Lets writing to a pipe or connection that nobody reads fail, instead of
/// ending the program.
void ignoreBrokenPipes() {
  if (isWindows) return;
  const brokenPipe = 13;
  _setSignalHandler(brokenPipe, _ignore);
}

const _default = 0;
const _ignore = 1;

void _setSignalHandler(int signal, int handler) {
  if (isDarwin) {
    _signal(signal, handler);
  } else {
    final action = Bytes(32)..set64(0, handler);
    systemCall(_Call.setAction, signal, addressOf(action), 0, 8);
  }
}

/// A descriptor that can be read whenever [signal] arrived, which no longer has
/// its usual effect.
int openSignal(int signal) {
  if (isWindows) return _openWindowsSignal(signal);
  if (isDarwin) {
    final file = _own(_openFilter(signal, _signalFilter));
    if (file >= 0) _setSignalHandler(signal, _ignore);
    return file;
  }
  final signals = Bytes(8)..set64(0, 1 << signal - 1);
  systemCall(_Call.setMask, 0, addressOf(signals), 0, 8);
  return _own(
    systemCall(
      _Call.openSignal,
      -1,
      addressOf(signals),
      8,
      OpenFlags.closeOnExec,
    ),
  );
}

/// Takes what [file] of [openSignal] has. The same signal may have arrived more
/// than once.
void readSignal(int file) {
  if (isWindows) {
    _clearRecord(file);
  } else if (isDarwin) {
    PollerEvents(1).wait(file, 0);
  } else {
    readFile(file, Bytes(128), 0, 128);
  }
}

/// Gives [signal] its usual effect again.
void closeSignal(int file, int signal) {
  if (isWindows) _closeWindowsSignal(file);
  closeFile(file);
  if (isWindows) return;
  if (isDarwin) return _setSignalHandler(signal, _default);
  final signals = Bytes(8)..set64(0, 1 << signal - 1);
  systemCall(_Call.setMask, 1, addressOf(signals), 0, 8);
}
