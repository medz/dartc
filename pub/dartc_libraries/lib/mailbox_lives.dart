part of 'mailbox.dart';

// How a mailbox starts, and what the next one has of it when it ends.

/// Holds a closed mailbox whose chunks and wait the next one can have, or 0.
int get _sparePlace => sharedWord() + 32;

/// The first closed mailbox that has nothing any more, or 0.
int get _emptyPlace => sharedWord() + 48;

/// The first mailbox of those that exhausted stacks left, or 0.
int get _abandonedPlace => sharedWord() + 56;

/// Numbers from here on could reach [noSuchReceiver] in one more isolate.
const _mostNumbers = 1 << 30;

void freeMailboxes() {
  final spare = loadInt64(_sparePlace);
  if (spare != 0) _releaseMailbox(spare);
  freeMailboxMemory();
}

/// Takes all that [place] holds, of which nobody else gets anything.
int _takeAll(int place) {
  while (true) {
    final first = loadInt64(place);
    if (first == 0 || compareExchange(place, first, 0) == first) return first;
  }
}

/// Adds the [mailbox] to the list at [place].
void _push(int place, int mailbox) {
  while (true) {
    final first = loadInt64(place);
    store64(mailbox + _next, first);
    if (compareExchange(place, first, mailbox) == first) return;
  }
}

/// The words of a mailbox, which an ended isolate can have had. Only its number
/// tells a message for that from one for the next.
int _takeWords() {
  final first = _takeAll(_emptyPlace);
  if (first == 0) return keepMailboxMemory(_mailboxBytes);
  var others = loadInt64(first + _next);
  while (others != 0 && compareExchange(_emptyPlace, 0, others) != 0) {
    final next = loadInt64(others + _next);
    _push(_emptyPlace, others);
    others = next;
  }
  return first;
}

/// Leaves the words at [address] to another mailbox, unless C may send there,
/// whose messages only their receiver can read.
void _leaveWords(int address) {
  if (!_isKnownToC(address) && loadInt64(address + _numbers) < _mostNumbers) {
    _push(_emptyPlace, address);
  }
}

bool _isKnownToC(int mailbox) =>
    loadInt64(mailbox + _isKept) | loadInt64(mailbox + _places) != 0;

/// A mailbox for a thread that is yet to start. What exhausted stacks left is
/// freed before, for which [refuse] gets the messages.
int makeMailbox(void Function(int message) refuse) {
  for (var left = _takeAll(_abandonedPlace); left != 0;) {
    final next = loadInt64(left + _next);
    _clear(left, refuse);
    left = next;
  }
  return _open(_takeWords());
}

/// Gives the words at [address] what a mailbox needs.
int _open(int address) {
  final spare = loadInt64(_sparePlace);
  if (spare != 0 && compareExchange(_sparePlace, spare, 0) == spare) {
    for (final at in const [_signal, _reader, _firstMessage, _firstControl]) {
      store64(address + at, loadInt64(spare + at));
    }
    _leaveWords(spare);
  } else {
    final (reader, writer) = openWait();
    store64(address + _signal, writer);
    store64(address + _reader, reader);
    store64(address + _firstMessage, _newChunk());
    store64(address + _firstControl, _newChunk());
  }
  final life = loadInt64(address + _numbers);
  store64(address + _life, life);
  if (interrupts()) _freeHome(address, _unknown, _takeHome(address));
  store64(address + _numbers, life + 2);
  store64(address + _waits, 0);
  store64(address, loadInt64(address + _firstMessage));
  store64(address + _controls, loadInt64(address + _firstControl));
  return address;
}

/// Keep one set of queues and waits for reuse. Only a library that starts
/// workers has a hook to release the spare when its image is unloaded.
void _leave(int address) {
  if ((!isLibrary || currentIsolate() != 0) &&
      compareExchange(_sparePlace, 0, address) == 0) {
    return;
  }
  _releaseMailbox(address);
}

void _releaseMailbox(int address) {
  _freeChunk(loadInt64(address + _firstMessage));
  _freeChunk(loadInt64(address + _firstControl));
  closeWait(loadInt64(address + _reader), loadInt64(address + _signal));
  _leaveWords(address);
}

/// Ends the [mailbox] of this thread when it can neither make an object nor use
/// the memory of C. The next [makeMailbox] frees what is in it. If the stack
/// ended in [closeMailbox], what that has not freed stays.
void abandonMailbox(int mailbox) {
  final message = _closePlace(mailbox);
  final control = _closePlace(controlsOf(mailbox));
  if (interrupts()) _leaveHome(mailbox);
  if (_Mailbox._isClosing) return;
  final known = _Mailbox._known!;
  store64(mailbox + _lastMessage, message);
  store64(mailbox + _lastControl, control);
  store64(mailbox + _firstMessage, known._messages._next);
  store64(mailbox + _firstControl, known._controlled._next);
  known._endWait();
  closePoller();
  _push(_abandonedPlace, mailbox);
}

/// Frees what is in the abandoned mailbox at [address]. What C sent there has
/// lost who can read it.
void _clear(int address, void Function(int message) refuse) {
  final messages = _Queue(address, loadInt64(address + _firstMessage));
  final controlled = _Queue(
    controlsOf(address),
    loadInt64(address + _firstControl),
  );
  final isKnownToC = _isKnownToC(address);
  store64(
    address + _firstMessage,
    messages.empty(loadInt64(address + _lastMessage), (message) {
      if (!isKnownToC && loadInt64(message + 8) >= 0) refuse(message);
    }),
  );
  store64(
    address + _firstControl,
    controlled.empty(loadInt64(address + _lastControl), refuse),
  );
  _leave(address);
}

// The home of a mailbox is what its isolate has for itself, or one of these. Its
// lowest bit tells that some thread uses it, which others wait for.
const _unknown = 0;
const _interrupted = 2;

int _takeHome(int mailbox) {
  while (true) {
    final home = loadShared(mailbox + _home);
    if (home & 1 == 0 &&
        compareExchange(mailbox + _home, home, home | 1) == home) {
      return home;
    }
    sleep(1000);
  }
}

/// Puts [home] in the place of the one [taken].
void _freeHome(int mailbox, int home, int taken) =>
    compareExchange(mailbox + _home, taken | 1, home);

/// Lets others interrupt this isolate from now on. One may have tried before.
void _tellHome(int mailbox) {
  final own = currentIsolate(), known = _takeHome(mailbox);
  if (known == _interrupted) store64(own + interruption, 1);
  _freeHome(mailbox, own, known);
}

/// Nobody touches what the isolate has for itself after this.
void _leaveHome(int mailbox) =>
    _freeHome(mailbox, _interrupted, _takeHome(mailbox));

/// Has the isolate with that [life] end as soon as it asks [isInterrupted], if
/// it still has the [mailbox].
void interruptIsolate(int mailbox, int life) {
  final home = _takeHome(mailbox);
  final isIt = lifeOf(mailbox) == life;
  if (isIt && home > _interrupted) store64(home + interruption, 1);
  _freeHome(mailbox, isIt && home == _unknown ? _interrupted : home, home);
}
