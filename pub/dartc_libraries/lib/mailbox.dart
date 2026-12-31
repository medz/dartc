/// Messages that any thread sends to the one that runs the program.
///
/// They lie one after the other in chunks of memory that all threads see. No
/// thread ever waits for another to send one.
library;

import 'package:dartc_libraries/event_loop.dart';
import 'package:dartc_libraries/primitives.dart';
import 'package:dartc_libraries/system/poller.dart';
import 'package:dartc_libraries/system/system.dart';
import 'package:dartc_libraries/table.dart';

part 'mailbox_lives.dart';

/// Handles the messages with its number.
@pragma('vm:isolate-unsendable')
abstract class Receiver() {
  /// Tells it from every other receiver of this mailbox, earlier ones too.
  var _number = -1;

  /// The [message] starts with its size and the number of this. Its memory
  /// ends with this call.
  void receive(int message);

  /// Gives back what a [message] has besides its own memory, since the thread
  /// ends before it is handled.
  void drop(int message) {}

  /// Every message has come that was sent before the end.
  void onClosed() {}
}

/// Where threads send messages for this one.
int get mailbox => _Mailbox.instance.address;

/// Where they send what comes before any message that waits.
int controlsOf(int mailbox) => mailbox + _controls;

/// Tells the isolate that has [mailbox] from all that had it before. The next
/// number is for this one as well.
int lifeOf(int mailbox) => loadInt64(mailbox + _life);

/// The number that control messages for that isolate have.
int controlNumberOf(int mailbox) => ~lifeOf(mailbox);

/// The number of the first receiver there, to which others can send before it
/// is added.
int firstReceiverOf(int mailbox) => lifeOf(mailbox) + 2 << 31;

/// A number that nothing else has got or gets in this mailbox.
int takeNumber() {
  final place = mailbox + _numbers, number = loadInt64(place);
  store64(place, number + 1);
  return number;
}

/// The [mailbox] for code of C that keeps it. No later isolate gets it then.
int mailboxForC() {
  store64(mailbox + _isKept, 1);
  return mailbox;
}

/// Handles what comes there.
void Function(int message)? onControl;

/// Gets the messages whose receiver is gone.
void Function(int message)? onUndelivered;

final _receivers = Table<Receiver>();
const _indexMask = 0x7fffffff;

/// The number for messages to [receiver].
int addReceiver(Receiver receiver) =>
    receiver._number = takeNumber() << 31 | _receivers.add(receiver);

/// Ends [receiver] at once.
void removeReceiver(Receiver receiver) {
  _receivers.remove(receiver._number & _indexMask);
  forgetPlace(mailbox, receiver._number);
  receiver._number = -1;
}

/// Ends the receiver [number] after the messages sent by now, for which the
/// program goes on.
void closeReceiver(int number) {
  holdProgram();
  endReceiver(mailbox, number);
}

/// As [closeReceiver] for a receiver of any [mailbox]. For what holds the
/// program there it is no longer open.
void endReceiver(int mailbox, int number) {
  final message = reserveMessage(mailbox, 16);
  if (message == 0) return;
  store64(message + 8, ~number);
  postMessage(mailbox, message, 16);
}

/// The one number that C has for the receiver [number] of [mailbox]. It leads
/// to these two and to what C has for another one there.
int placeForC(int mailbox, int number) {
  while (true) {
    final first = loadInt64(mailbox + _places);
    for (var place = first; place != 0; place = loadInt64(place + 16)) {
      if (loadInt64(place + 8) == number) return place;
    }
    final place = keepMemory(24);
    store64(place, mailbox);
    store64(place + 8, number);
    store64(place + 16, first);
    if (compareExchange(mailbox + _places, first, place) == first) return place;
  }
}

/// What the second word of a [placeForC] is after its receiver.
const noReceiver = -2;

/// The number of a receiver that no mailbox ever has.
const noSuchReceiver = 1 << 62;

/// Tells C that the receiver [number] is gone. Whether it was there.
bool forgetPlace(int mailbox, int number) {
  for (
    var place = loadInt64(mailbox + _places);
    place != 0;
    place = loadInt64(place + 16)
  ) {
    if (compareExchange(place + 8, number, noReceiver) == number) return true;
  }
  return false;
}

// The words of a mailbox: where the next message goes and the first spare chunk,
// the same for control messages, whether its thread waits for one, what wakes it,
// and then for its thread alone what it waits with and the first place of each.
// Then come what C has for its receivers and whether C has it itself, the next
// number and that of its isolate, the last place of each that an exhausted stack
// leaves, the next mailbox in a list of those without a thread, and what the
// isolate has for itself, by which others interrupt it.
//
// A chunk starts at a multiple of its size, with a bit for each word of it. That
// of the first word of a message is one once the message is written. The bits for
// the bits themselves have no use, and a spare chunk has two words there: the
// first message of the next spare chunk, and how many there are from it on.
const _spares = 8;
const _controls = 16;
const _waits = 32;
const _signal = 40;
const _reader = 48;
const _firstMessage = 56;
const _firstControl = 64;
const _places = 72;
const _isKept = 80;
const _numbers = 88;
const _life = 96;
const _lastMessage = 104;
const _lastControl = 112;
const _next = 120;
const _home = 128;
const _mailboxBytes = 136;
const _mapBytes = chunkBytes >> 6;

/// The spare chunks of a queue take a mebibyte at most.
const _mostSpares = 1 << 4;

/// Leads from the last message of a chunk to the next chunk.
const _link = -1;
const _linkBytes = 16;

/// The place in a mailbox that takes no messages any more.
const _closed = 0;

/// Gives where the first message goes.
int _newChunk() => mapChunk() + _mapBytes;

void _freeChunk(int first) => unmapMemory(first - _mapBytes, chunkBytes);

/// Where the bit of [place] is.
int _mapWord(int place) => place & -chunkBytes | place >> 6 & (_mapBytes - 8);

/// Lets the reader have what is written at [place].
void _publish(int place) {
  final word = _mapWord(place), bit = 1 << (place >> 3 & 63);
  var bits = loadInt64(word);
  while (true) {
    final found = compareExchange(word, bits, bits | bit);
    if (found == bits) return;
    bits = found;
  }
}

// These run on threads that the program does not know. They must not touch an
// object or a variable.

/// Takes all spare chunks of [queue], so that nobody else reads or frees them.
/// Gives where the first message of the first one goes, or 0.
int _takeSpares(int queue) {
  final first = loadInt64(queue + _spares);
  return first != 0 && compareExchange(queue + _spares, first, 0) == first
      ? first
      : 0;
}

/// Gives [queue] the spare chunks from [first] on, unless it has got others.
void _giveSpares(int queue, int first) {
  if (compareExchange(queue + _spares, 0, first) != 0) _freeSpares(first);
}

void _freeSpares(int first) {
  while (first != 0) {
    final next = loadInt64(first - _mapBytes);
    _freeChunk(first);
    first = next;
  }
}

/// A chunk without a message.
int _emptyChunk(int queue) {
  final first = _takeSpares(queue);
  if (first == 0) return _newChunk();
  final others = loadInt64(first - _mapBytes);
  if (others != 0) _giveSpares(queue, others);
  return first;
}

/// Memory for a message of [bytes], a multiple of eight, in [queue], which is a
/// mailbox or its controls. The messages come in the order of this. Zero if the
/// thread has ended.
int reserveMessage(int queue, int bytes) {
  while (true) {
    final place = loadInt64(queue);
    if (place == _closed) {
      // Another sender can have given them after the end.
      _freeSpares(_takeSpares(queue));
      return 0;
    }
    if ((place & (chunkBytes - 1)) + bytes <= chunkBytes - _linkBytes) {
      if (compareExchange(queue, place, place + bytes) == place) return place;
      continue;
    }
    final next = _emptyChunk(queue);
    if (compareExchange(queue, place, next) == place) {
      store64(place + 8, next);
      store64(place, _link);
      _publish(place);
    } else {
      _freeChunk(next);
    }
  }
}

/// Sends the [message] of [bytes] to [mailbox] once all of it is written.
void postMessage(int mailbox, int message, int bytes) {
  store64(message, bytes);
  _publish(message);
  final waits = mailbox + _waits;
  if (loadShared(waits) == 1 && compareExchange(waits, 1, 0) == 1) {
    wake(loadInt64(mailbox + _signal), mailbox);
  }
}

/// Gives the last place.
int _closePlace(int queue) {
  while (true) {
    final place = loadInt64(queue);
    if (compareExchange(queue, place, _closed) == place) return place;
  }
}

/// The messages of [_queue] from [_next] on, in the order of their places.
final class _Queue(final int _queue, var int _next) {
  int get next => _next;

  /// Whether the next message is written. Also makes what its sender wrote
  /// visible here.
  bool get isReady {
    while (true) {
      if (loadShared(_mapWord(_next)) >> (_next >> 3 & 63) & 1 == 0) {
        return false;
      }
      if (loadInt64(_next) != _link) return true;
      rare();
      _leaveChunk();
    }
  }

  /// Gives [handle] the next message, which is ready.
  void take(void Function(int message) handle) {
    final message = _next;
    _next = message + loadInt64(message);
    handle(message);
  }

  /// Goes on in the next chunk and makes the one that ends here a spare one.
  void _leaveChunk() {
    final chunk = _next & -chunkBytes, first = chunk + _mapBytes;
    _next = loadInt64(_next + 8);
    final others = _takeSpares(_queue);
    final count = others == 0 ? 0 : loadInt64(others - _mapBytes + 8);
    if (count == _mostSpares) {
      _freeChunk(first);
      return _giveSpares(_queue, others);
    }
    Bytes.at(chunk, _mapBytes).fill(0, _mapBytes, 0);
    store64(chunk, others);
    store64(chunk + 8, count + 1);
    _giveSpares(_queue, first);
  }

  /// Ends the queue as [empty] does.
  int close(void Function(int message) drop) =>
      empty(_closePlace(_queue), drop);

  /// Gives [drop] what is left before the [end] of the closed queue. Gives where
  /// the first message goes in the last chunk, which is as good as new.
  int empty(int end, void Function(int message) drop) {
    // Who has a place still writes there.
    while (_next != end) {
      isReady ? take(drop) : sleep(1000);
    }
    _freeSpares(_takeSpares(_queue));
    final chunk = end & -chunkBytes;
    Bytes.at(chunk, _mapBytes).fill(0, _mapBytes, 0);
    return chunk + _mapBytes;
  }
}

/// Nanoseconds that a thread looks for the next message before it sleeps.
const _moment = 20000;

final class _Mailbox._(final int address) extends Watcher {
  final _messages = _Queue(address, loadInt64(address + _firstMessage));
  final _controlled = _Queue(
    controlsOf(address),
    loadInt64(address + _firstControl),
  );

  /// Whether the pipe is empty until someone wakes this.
  var _isArmed = false;

  /// How often it sleeps at once, and how often it did after the last look that
  /// was in vain.
  var _sleeps = 0;
  var _slept = 0;

  this : super(loadInt64(address + _reader)) {
    watch(forReading: true, forWriting: false);
    if (interrupts()) _tellHome(address);
  }

  static _Mailbox? _known;
  static var _isClosing = false;

  /// An isolate that nobody started gets words that no other had if it has
  /// nothing that refuses the messages for that.
  static _Mailbox get instance => _known ??= _Mailbox._(
    _open(
      isLibrary && currentIsolate() != 0 && onUndelivered != null
          ? _takeWords()
          : keepMailboxMemory(_mailboxBytes),
    ),
  ).._arm();

  @override
  bool get keepsRunning => false;

  @override
  void onReadable() {
    if (_isArmed) clearWait(file);
    _isArmed = false;
    handle();
    _comesSoon() ? readAgain() : rest();
  }

  /// Handles the messages that have come, but none that their handling causes,
  /// before other events have their turn.
  void handle() {
    _takeControls();
    final end = loadInt64(address);
    while (_messages.next != end && _messages.isReady) {
      if (_messages.next == end) break;
      _messages.take(_deliver);
    }
  }

  /// Sleeps until someone wakes this.
  void rest() {
    _arm();
    if ((_messages.isReady || _controlled.isReady) && _disarm()) readAgain();
  }

  /// Whether a message comes within a moment. To wake a thread takes about that
  /// long, so that two which answer each other are faster if neither sleeps. A
  /// moment in vain makes it look half as often, down to one in 1024 times.
  bool _comesSoon() {
    if (_sleeps > 0) {
      _sleeps--;
      return false;
    }
    final end = monotonicNanoseconds() + _moment;
    do {
      for (var i = 0; i < 32; i++) {
        if (_messages.isReady || _controlled.isReady) {
          if (_slept > 0) _slept--;
          return true;
        }
      }
    } while (monotonicNanoseconds() < end);
    _sleeps = _slept = _slept * 2 + 1 & 1023;
    return false;
  }

  void _arm() {
    compareExchange(address + _waits, 0, 1);
    _isArmed = true;
  }

  /// Lets nobody wake this. False if someone already does.
  bool _disarm() {
    if (compareExchange(address + _waits, 1, 0) != 1) return false;
    _isArmed = false;
    return true;
  }

  /// Leaves the pipe empty when no more messages come.
  void _endWait() {
    // Who took the word is going to write to the pipe.
    if (_isArmed && !_disarm()) clearWait(file);
  }

  void _takeControls() {
    while (_controlled.isReady) {
      _controlled.take(_control);
    }
  }

  void _control(int message) =>
      loadInt64(message + 8) == controlNumberOf(address)
      ? onControl!(message)
      : onUndelivered!(message);

  void _deliver(int message) {
    final number = loadInt64(message + 8);
    final isLast = number < 0;
    final id = isLast ? ~number : number;
    final receiver = _receivers[id & _indexMask];
    if (receiver == null || receiver._number != id) {
      if (!isLast) onUndelivered!(message);
      return;
    }
    if (isLast) {
      removeReceiver(receiver);
      receiver.onClosed();
      letProgramEnd();
    } else {
      receiver.receive(message);
      runTasks();
    }
  }

  @override
  void onWritable() {}
}

/// Takes over a mailbox of [makeMailbox] on the thread that it is for, and
/// handles what it has already. Nobody has to wake the thread for that. What was
/// sent to an earlier isolate can come before the message after which [hasStarted]
/// holds.
void adoptMailbox(int mailbox, bool Function() hasStarted) {
  final known = _Mailbox._known = _Mailbox._(mailbox);
  awaitControls(hasStarted);
  runTasks();
  known
    ..handle()
    ..rest();
}

/// Handles the control messages that have come. A pause among them ends the wait
/// for messages, of which some can have come by then.
void takeControls() {
  final mailbox = _Mailbox.instance, isArmed = mailbox._isArmed;
  mailbox._takeControls();
  if (isArmed && !mailbox._isArmed) mailbox.readAgain();
}

/// Handles control messages, and nothing else, until [isOver]. Only the start and
/// the handling of a message can ask for this.
void awaitControls(bool Function() isOver) {
  final mailbox = _Mailbox.instance;
  while (!isOver()) {
    mailbox._arm();
    if (!mailbox._controlled.isReady || !mailbox._disarm()) {
      clearWait(mailbox.file);
    }
    mailbox._isArmed = false;
    while (!isOver() && mailbox._controlled.isReady) {
      mailbox._controlled.take(mailbox._control);
    }
  }
}

void closeRootMailbox() {
  if (_Mailbox._known == null) {
    closePoller();
  } else {
    closeMailbox();
  }
}

/// Ends the mailbox of this thread, which waits for nothing any more. What is sent
/// there from now on is lost.
void closeMailbox() {
  _Mailbox._isClosing = true;
  final mailbox = _Mailbox.instance, address = mailbox.address;
  if (interrupts()) _leaveHome(address);
  final messages = mailbox._messages.close((message) {
    final number = loadInt64(message + 8);
    if (number < 0) return;
    final receiver = _receivers[number & _indexMask];
    receiver != null && receiver._number == number
        ? receiver.drop(message)
        : onUndelivered?.call(message);
  });
  final controls = mailbox._controlled.close(onUndelivered!);
  mailbox._endWait();
  store64(address + _firstMessage, messages);
  store64(address + _firstControl, controls);
  mailbox.unwatch();
  closePoller();
  _leave(address);
}
