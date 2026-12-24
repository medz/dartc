part of 'system.dart';

// The console tells what a user does to it on a thread of its own, which finds
// who waits in a list that all isolates share: the signal that it waits for, or
// zero, its record and the next entry.
int get _firstSignal => sharedWord() + 16;
const _signalRecord = 8;
const _nextWindowsSignal = 16;
const _windowsSignalBytes = 24;

const _hangUp = 1;
const _interrupt = 2;

int _openWindowsSignal(int signal) {
  const notSupported = 50;
  if (signal > _interrupt) return -notSupported;
  final (file, _) = _openWindowsWait();
  final entry = keepMemory(_windowsSignalBytes);
  store64(entry, signal);
  store64(entry + _signalRecord, file);
  while (true) {
    final next = loadInt64(_firstSignal);
    store64(entry + _nextWindowsSignal, next);
    if (compareExchange(_firstSignal, next, entry) == next) break;
  }
  final result = _called(
    _setConsoleHandler(
      codeForThreads<Int32 Function(Uint32)>(_onConsoleEvent),
      1,
    ),
  );
  return result < 0 ? result : file;
}

/// Each entry adds the handler once more, and takes one away.
void _closeWindowsSignal(int file) {
  for (
    var entry = loadInt64(_firstSignal);
    entry != 0;
    entry = loadInt64(entry + _nextWindowsSignal)
  ) {
    if (loadInt64(entry + _signalRecord) == file) store64(entry, 0);
  }
  _setConsoleHandler(
    codeForThreads<Int32 Function(Uint32)>(_onConsoleEvent),
    0,
  );
}

/// Gives one if someone waits for [event], so that it has no usual effect.
int _onConsoleEvent(int event) {
  const closesConsole = 2;
  final signal = event == 0
      ? _interrupt
      : event == closesConsole
      ? _hangUp
      : 0;
  if (signal == 0) return 0;
  var isAwaited = 0;
  for (
    var entry = loadInt64(_firstSignal);
    entry != 0;
    entry = loadInt64(entry + _nextWindowsSignal)
  ) {
    if (loadInt64(entry) != signal) continue;
    _wakeRecord(loadInt64(entry + _signalRecord));
    isAwaited = 1;
  }
  // The process ends once this returns for a console that closes.
  if (signal == _hangUp && isAwaited == 1) _pause(_forever);
  return isAwaited;
}
