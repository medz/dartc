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

/// Handles what comes there.
void Function(int message)? onControl;

/// Gets the messages whose receiver is gone.
void Function(int message)? onUndelivered;

final _receivers = Table<Receiver>();
var _added = 0;
const _indexMask = 0x7fffffff;

/// The number for messages to [receiver].
int addReceiver(Receiver receiver) =>
    receiver._number = _added++ << 31 | _receivers.add(receiver);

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

// The words of a mailbox: where the next message goes, whether its thread waits
// for one, what wakes it, where the next control message goes, and then for its
// thread alone what it waits with and the first place of each. The last leads to
// what C has for its receivers. A chunk starts at a multiple of its size and has
// zeros where no message has been written.
const _waits = 8;
const _signal = 16;
const _controls = 24;
const _reader = 32;
const _firstMessage = 40;
const _firstControl = 48;
const _places = 56;
const _mailboxBytes = 64;
const _chunkBytes = 1 << 16;

/// Leads from the last message of a chunk to the next chunk.
const _link = -1;
const _linkBytes = 16;

/// The place in a mailbox that takes no messages any more.
const _closed = 0;

/// Holds a closed mailbox whose chunks and wait the next one can have, or 0.
int get _sparePlace => sharedWord() + 32;

/// A mailbox for a thread that is yet to start.
int makeMailbox() {
  final address = keepMemory(_mailboxBytes);
  final spare = loadInt64(_sparePlace);
  if (spare != 0 && compareExchange(_sparePlace, spare, 0) == spare) {
    for (final at in const [_signal, _reader, _firstMessage, _firstControl]) {
      store64(address + at, loadInt64(spare + at));
    }
  } else {
    final (reader, writer) = openWait();
    store64(address + _signal, writer);
    store64(address + _reader, reader);
    store64(address + _firstMessage, _newChunk());
    store64(address + _firstControl, _newChunk());
  }
  store64(address, loadInt64(address + _firstMessage));
  store64(address + _waits, 0);
  store64(address + _controls, loadInt64(address + _firstControl));
  return address;
}

/// Leaves what the closed mailbox at [address] has to the next one, unless
/// another did that already.
void _leave(int address) {
  if (compareExchange(_sparePlace, 0, address) == 0) return;
  unmapMemory(loadInt64(address + _firstMessage) - _linkBytes, _chunkBytes);
  unmapMemory(loadInt64(address + _firstControl) - _linkBytes, _chunkBytes);
  closeFile(loadInt64(address + _reader));
  closeFile(loadInt64(address + _signal));
}

int _newChunk() => mapMemory(_chunkBytes, alignment: _chunkBytes) + _linkBytes;

// These run on threads that the program does not know. They must not touch an
// object or a variable.

/// Memory for a message of [bytes], a multiple of eight, in [queue], which is a
/// mailbox or its controls. The messages come in the order of this. Zero if the
/// thread has ended.
int reserveMessage(int queue, int bytes) {
  while (true) {
    final place = loadInt64(queue);
    if (place == _closed) return 0;
    if ((place & (_chunkBytes - 1)) + bytes <= _chunkBytes - _linkBytes) {
      if (compareExchange(queue, place, place + bytes) == place) return place;
      continue;
    }
    final next = _newChunk();
    if (compareExchange(queue, place, next) == place) {
      store64(place + 8, next);
      compareExchange(place, 0, _link);
    } else {
      unmapMemory(next - _linkBytes, _chunkBytes);
    }
  }
}

/// Sends the [message] of [bytes] to [mailbox] once all of it is written.
void postMessage(int mailbox, int message, int bytes) {
  compareExchange(message, 0, bytes);
  if (compareExchange(mailbox + _waits, 1, 0) == 1) {
    wake(loadInt64(mailbox + _signal), mailbox);
  }
}

/// Lets [mailbox] take no more messages when its thread can use no object. What
/// is in it stays in memory.
void abandonMailbox(int mailbox) {
  _closePlace(mailbox);
  _closePlace(controlsOf(mailbox));
}

/// Gives the last place.
int _closePlace(int queue) {
  while (true) {
    final place = loadInt64(queue);
    if (compareExchange(queue, place, _closed) == place) return place;
  }
}

/// The messages from [_next] on, in the order of their places.
final class _Queue(var int _next) {
  int get next => _next;

  /// Whether the next message is written. Also makes what its sender wrote
  /// visible here.
  bool get isReady {
    while (true) {
      final size = compareExchange(_next, 0, 0);
      if (size != _link) return size != 0;
      final next = loadInt64(_next + 8);
      _freeChunk();
      _next = next;
    }
  }

  /// Gives [handle] the next message, which is ready.
  void take(void Function(int message) handle) {
    final message = _next;
    _next = message + loadInt64(message);
    handle(message);
  }

  void _freeChunk() => unmapMemory(_next & -_chunkBytes, _chunkBytes);

  /// Ends the queue at [place] and gives [drop] what is left in it. Gives where
  /// the first message goes in the last chunk, which is as good as new.
  int close(int place, void Function(int message) drop) {
    final end = _closePlace(place);
    // Who has a place still writes there.
    while (_next != end) {
      isReady ? take(drop) : sleep(1000);
    }
    final start = end & -_chunkBytes;
    final used = end - start;
    Bytes.at(start, used).fill(0, used, 0);
    return start + _linkBytes;
  }
}

final class _Mailbox._(final int address) extends Watcher {
  final _messages = _Queue(loadInt64(address + _firstMessage));
  final _controlled = _Queue(loadInt64(address + _firstControl));

  /// Whether the pipe is empty until someone wakes this.
  var _isArmed = false;

  this : super(loadInt64(address + _reader)) {
    watch(forReading: true, forWriting: false);
  }

  static _Mailbox? _known;
  static _Mailbox get instance => _known ??= _Mailbox._(makeMailbox()).._arm();

  @override
  bool get keepsRunning => false;

  @override
  void onReadable() {
    clearWait(file);
    _isArmed = false;
    handle();
  }

  /// Handles the messages that have come, but none that their handling causes,
  /// before other events have their turn.
  void handle() {
    _takeControls();
    final end = loadInt64(address);
    while (_messages.next != end && _messages.isReady) {
      if (_messages.next == end) break;
      _messages.take(_deliver);
      _takeControls();
    }
    _arm();
    if (_messages.isReady || _controlled.isReady) _disarm();
  }

  void _arm() {
    compareExchange(address + _waits, 0, 1);
    _isArmed = true;
  }

  /// Wakes this at once.
  void _disarm() {
    if (compareExchange(address + _waits, 1, 0) == 1) {
      wake(loadInt64(address + _signal), address);
    }
  }

  void _takeControls() {
    while (_controlled.isReady) {
      _controlled.take(onControl!);
      runTasks();
    }
  }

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
/// handles what it has already. Nobody has to wake the thread for that.
void adoptMailbox(int mailbox) =>
    (_Mailbox._known = _Mailbox._(mailbox)).handle();

/// Handles control messages, and nothing else, until [isOver]. Only a control
/// message can ask for this.
void awaitControls(bool Function() isOver) {
  final mailbox = _Mailbox.instance;
  while (!isOver()) {
    mailbox._arm();
    if (mailbox._controlled.isReady) mailbox._disarm();
    clearWait(mailbox.file);
    mailbox._isArmed = false;
    mailbox._takeControls();
  }
}

/// Ends the mailbox of this thread, which waits for nothing any more. What is sent
/// there from now on is lost.
void closeMailbox() {
  final mailbox = _Mailbox.instance, address = mailbox.address;
  final messages = mailbox._messages.close(address, (message) {
    final number = loadInt64(message + 8);
    if (number < 0) return;
    final receiver = _receivers[number & _indexMask];
    receiver != null && receiver._number == number
        ? receiver.drop(message)
        : onUndelivered?.call(message);
  });
  final controls = mailbox._controlled.close(
    controlsOf(address),
    onUndelivered!,
  );
  // Who took the word is going to write to the pipe.
  if (compareExchange(address + _waits, 1, 0) != 1 && mailbox._isArmed) {
    clearWait(mailbox.file);
  }
  store64(address + _firstMessage, messages);
  store64(address + _firstControl, controls);
  mailbox.unwatch();
  closePoller();
  _leave(address);
}
