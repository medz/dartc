part of 'system.dart';

// No call tells when the standard input has something: a pipe that another
// program made waits in every read, and a console is ready for a key that gives
// no text. So a thread reads ahead, once this isolate waits for the input. The
// words of an operation have what it got, or an error, and how much of that is
// taken.
const _inputCount = _operation;
const _inputTaken = _operation + 8;
const _typedUnits = 4096;

/// Ctrl+Z at the start of a line.
const _endOfTyped = 0x1a;

/// The record of the standard input once something waited for it.
var _input = 0;

int _openInput() {
  if (_input != 0) return _input;
  final file = _openRecord(_inputKind, _handleOf(0), _newEvent());
  _input = _recordOf(file);
  store64(_input + _recordHeld, mapMemory(_heldBytes));
  return _input;
}

/// Reads ahead unless it did.
void _beginInput(int record) {
  const takesLong = 0x10;
  store64(record + _recordBusy, 1);
  _queueWork(_readAheadCode, record, takesLong);
}

final _readAheadCode = codeForThreads<Uint32 Function(IntPtr)>(_readAhead);

int _readAhead(int record) {
  final file = loadInt64(record + _recordObject);
  final held = loadInt64(record + _recordHeld);
  final count = record + _inputCount;
  final isTyped = _consoleMode(file, count) != 0;
  store64(count, 0);
  if (isTyped) {
    const text = _heldBytes - 2 * _typedUnits;
    final done = _readConsole(file, held + text, _typedUnits, count, 0);
    final units = loadInt64(count);
    if (done == 0) {
      store64(count, -_lastError());
    } else if (units == 0 || loadUint16(held + text) == _endOfTyped) {
      store64(count, 0);
    } else {
      final size = _wideToMultiByte(
        _activePage,
        0,
        held + text,
        units,
        held,
        text,
        0,
        0,
      );
      store64(count, size);
    }
  } else if (_readFile(file, held, _heldBytes, count, 0) == 0) {
    final error = _lastError();
    store64(count, error == _brokenPipe ? 0 : -error);
  }
  store64(record + _inputTaken, 0);
  _setEvent(loadInt64(record));
  return 0;
}

int _readInput(int record, int to, int most) {
  if (loadInt64(record + _recordBusy) == 0) _beginInput(record);
  if (!_isReady(record)) return -ErrorCode.again;
  final count = loadInt64(record + _inputCount);
  // The end and errors stay.
  if (count <= 0) return count;
  final taken = loadInt64(record + _inputTaken);
  final size = min(most, count - taken);
  final held = loadInt64(record + _recordHeld);
  Bytes.at(to, size).copy(0, Bytes.at(held + taken, size), 0, size);
  store64(record + _inputTaken, taken + size);
  if (taken + size == count) {
    _resetEvent(loadInt64(record));
    store64(record + _recordBusy, 0);
  }
  return size;
}
