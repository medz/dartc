part of 'tls.dart';

/// What Network.framework tells a connection. Each message has its kind and two
/// words after the head, and [output] and [content] have bytes after them.
abstract final class _Event() {
  static const below = 0;
  static const output = 1;
  static const state = 2;
  static const question = 3;
  static const content = 4;
  static const written = 5;
  static const quiet = 6;
  static const above = 7;
  static const end = 8;
}

const _eventKind = 16;
const _eventFirst = 24;
const _eventSecond = 32;
const _eventBytes = 40;

/// Where a block keeps what it was made with.
const _captured = 32;

// Network.framework calls these on its own threads. They must not touch an
// object or a variable. The first argument is the block that each belongs to,
// whose words after its head start with the place of the connection. C leaves
// the upper bits of narrow arguments open.

int _word(int block, int index) => loadInt64(block + _captured + 8 * index);

int _tell(int place, int kind, int first, int second) {
  final mailbox = loadInt64(place);
  final message = reserveMessage(mailbox, _eventBytes);
  if (message == 0) return 0;
  store64(message + 8, loadInt64(place + 8));
  store64(message + _eventKind, kind);
  store64(message + _eventFirst, first);
  store64(message + _eventSecond, second);
  postMessage(mailbox, message, _eventBytes);
  return 0;
}

/// The connection reached the place of a framer.
int _onStart(int block, int framer) {
  const isReady = 1;
  _tell(
    _word(block, 0),
    _word(block, 1),
    callFunction(_word(block, 2), framer),
    0,
  );
  callFunction(_word(block, 3), framer, block + _captured + 32);
  return isReady;
}

/// A framer has bytes, which are taken piece by piece.
int _onBytes(int block, int framer) {
  const all = -1;
  while (callFunction(
            _word(block, 0),
            framer,
            1,
            all,
            0,
            block + _captured + 8,
          ) &
          0xff !=
      0) {}
  return 0;
}

/// Gives how many of the bytes it took.
int _onPiece(int block, int address, int length, int isEnd) {
  const most = 1 << 15;
  final count = length < most ? length : most;
  if (count == 0) return 0;
  final place = _word(block, 0), mailbox = loadInt64(place);
  final size = _eventBytes + (count + 7 & -8);
  final message = reserveMessage(mailbox, size);
  if (message == 0) return count;
  store64(message + 8, loadInt64(place + 8));
  store64(message + _eventKind, _word(block, 1));
  store64(message + _eventFirst, count);
  Bytes.at(
    message + _eventBytes,
    count,
  ).copy(0, Bytes.at(address, count), 0, count);
  postMessage(mailbox, message, size);
  return count;
}

int _onState(int block, int state, int error) =>
    _tell(_word(block, 0), _Event.state, state, _codeOf(block, error));

/// The number of [error], or 0. The function for it is the second word.
int _codeOf(int block, int error) =>
    error == 0 ? 0 : callFunction(_word(block, 1), error);

/// Asks whether to trust the other side. [answer] is a block that takes it.
int _onQuestion(int block, int metadata, int trust, int answer) => _tell(
  _word(block, 0),
  _Event.question,
  callFunction(_word(block, 1), trust),
  callFunction(_word(block, 2), answer),
);

/// The other side ended, or the connection did, which its state tells.
int _onEnd(int block, int data, int context, int isEnd, int error) =>
    error == 0 && isEnd & 0xff != 0
    ? _tell(_word(block, 0), _Event.end, 0, 0)
    : 0;

/// Gives TLS output, and tells once TLS has encrypted it.
int _deliverOutput(int block) {
  final data = _word(block, 2);
  callFunction(_word(block, 3), _word(block, 1), data);
  callFunction(_word(block, 4), data);
  return _tell(_word(block, 0), _Event.written, 0, 0);
}

/// Gives TLS input: the address and length of bytes, which this frees, and
/// whether they are the last.
int _deliverInput(int block) {
  final framer = _word(block, 0), address = _word(block, 1);
  final message = callFunction(_word(block, 4), framer);
  callFunction(
    _word(block, 5),
    framer,
    address,
    _word(block, 2),
    message,
    _word(block, 3),
  );
  callFunction(_word(block, 6), message);
  callFunction(_word(block, 7), address);
  return 0;
}

/// Lets the queue of the connection call [_onQuiet] after what TLS put there.
int _passOn(int block) {
  callFunction(
    _word(block, 1),
    _word(block, 2),
    _word(block, 0),
    _word(block, 3),
  );
  return 0;
}

int _onQuiet(int place) => _tell(place, _Event.quiet, 0, 0);
