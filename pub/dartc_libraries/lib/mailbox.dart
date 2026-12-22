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
abstract class Receiver() {
  /// The [message] starts with its size and the number of this. Its memory
  /// ends with this call.
  void receive(int message);

  /// Every message has come that was sent before the end.
  void onClosed();
}

/// Where threads send messages for this one.
int get mailbox => _Mailbox.instance.address;

int addReceiver(Receiver receiver) => _receivers.add(receiver);

/// Ends the receiver [index] after the messages sent by now, for which the
/// program goes on.
void closeReceiver(int index) {
  holdProgram();
  final message = reserveMessage(mailbox, 16);
  store64(message + 8, ~index);
  postMessage(mailbox, message, 16);
}

final _receivers = Table<Receiver>();

// The words of a mailbox: where the next message goes, whether its thread waits
// for one, and what wakes it. A chunk starts at a multiple of its size and has
// zeros where no message has been written.
const _waits = 8;
const _signal = 16;
const _mailboxBytes = 24;
const _chunkBytes = 1 << 16;

/// Leads from the last message of a chunk to the next chunk.
const _link = -1;
const _linkBytes = 16;

// These run on threads that the program does not know. They must not touch an
// object or a variable.

/// Memory for a message of [bytes], a multiple of eight, in [mailbox]. The
/// messages come in the order of this.
int reserveMessage(int mailbox, int bytes) {
  while (true) {
    final place = loadInt64(mailbox);
    if ((place & (_chunkBytes - 1)) + bytes <= _chunkBytes - _linkBytes) {
      if (compareExchange(mailbox, place, place + bytes) == place) return place;
      continue;
    }
    final chunk = mapMemory(_chunkBytes, alignment: _chunkBytes);
    if (compareExchange(mailbox, place, chunk + _linkBytes) == place) {
      store64(place + 8, chunk + _linkBytes);
      compareExchange(place, 0, _link);
    } else {
      unmapMemory(chunk, _chunkBytes);
    }
  }
}

/// Sends the [message] of [bytes] once all of it is written.
void postMessage(int mailbox, int message, int bytes) {
  compareExchange(message, 0, bytes);
  if (compareExchange(mailbox + _waits, 1, 0) == 1) {
    wake(loadInt64(mailbox + _signal), mailbox);
  }
}

final class _Mailbox._(super.file, final int address, var int _next)
    extends Watcher {
  static final instance = () {
    final address = mapMemory(_mailboxBytes);
    final first = mapMemory(_chunkBytes, alignment: _chunkBytes) + _linkBytes;
    final (reader, writer) = openWait();
    store64(address, first);
    store64(address + _waits, 1);
    store64(address + _signal, writer);
    return _Mailbox._(reader, address, first)
      ..watch(forReading: true, forWriting: false);
  }();

  @override
  bool get keepsRunning => false;

  /// Handles the messages that have come, but none that their handling causes,
  /// before other events have their turn.
  @override
  void onReadable() {
    clearWait(file);
    final end = loadInt64(address);
    while (_next != end && _takeNext()) {}
    compareExchange(address + _waits, 0, 1);
    if (compareExchange(_next, 0, 0) != 0 &&
        compareExchange(address + _waits, 1, 0) == 1) {
      wake(loadInt64(address + _signal), address);
    }
  }

  /// Handles the next message. False if it is not written yet.
  bool _takeNext() {
    final message = _next;
    // Also makes what the sender wrote visible here.
    final size = compareExchange(message, 0, 0);
    if (size == 0) return false;
    if (size == _link) {
      _next = loadInt64(message + 8);
      unmapMemory(message & -_chunkBytes, _chunkBytes);
      return true;
    }
    _next = message + size;
    final index = loadInt64(message + 8);
    if (index >= 0) {
      _receivers[index]!.receive(message);
      runTasks();
    } else {
      final receiver = _receivers[~index]!;
      _receivers.remove(~index);
      receiver.onClosed();
      letProgramEnd();
    }
    return true;
  }

  @override
  void onWritable() {}
}
