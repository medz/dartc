// Messages between isolates, in memory that all of them can reach.
import 'dart:collection' show ListQueue;
import 'dart:_heap/machine.dart' show load32, load64, store32, store64;
import 'dart:_heap/objects.dart' show randomBits, registerEvents;
import 'dart:_internal' show EventOrder, EventSource;
import 'dart:ffi' show Int32, Int64, Native, Void;

@Native<Int64 Function(Int64)>(symbol: 'malloc')
external int _allocate(int bytes);

@Native<Void Function(Int64)>(symbol: 'free')
external void _free(int address);

@Native<Int32 Function(Int64, Int64)>(symbol: 'pthread_mutex_init')
external int _initLock(int lock, int attributes);

@Native<Int32 Function(Int64)>(symbol: 'pthread_mutex_lock')
external int _lock(int lock);

@Native<Int32 Function(Int64)>(symbol: 'pthread_mutex_unlock')
external int _unlock(int lock);

@Native<Int32 Function(Int64)>(symbol: 'pipe')
external int _pipe(int files);

@Native<Int64 Function(Int32, Int64, Int64)>(symbol: 'read')
external int _readPipe(int file, int address, int count);

@Native<Int64 Function(Int32, Int64, Int64)>(symbol: 'write')
external int _writePipe(int file, int address, int count);

@Native<Int32 Function(Int32)>(symbol: 'close')
external int _closeFile(int file);

@Native<Int32 Function(Int64, Int64, Int32)>(symbol: 'poll')
external int _poll(int files, int count, int milliseconds);

// An inbox: a lock, the first and the last message, the ends of a pipe that
// wakes its isolate, its state, a copy of the name of its isolate, where the
// ports that C can post to are, once C can post to one of it, and the open
// ports that other isolates may know, each with the next one and its number.
// The lock guards all but the reading end. `Dart_PostCObject` has the same
// layout.
const _first = 64, _last = 72, _reading = 80, _writing = 88, _state = 96;
const _name = 104, _nativePorts = 112, _shared = 120, _inboxBytes = 128;

// Its states: whether its isolate takes messages, and whether there is a byte
// in the pipe.
const _isOpen = 1, _isWoken = 2;

// A message: the next one, the number of its port and where it is copied.
const _nextMessage = 0, _messagePort = 8, _messageData = 16;
const _messageBytes = 24;

/// What `poll` reads and writes: a file and what it waits for, then what
/// happened.
const _pollBytes = 8, _pollIn = 1;

/// Makes an inbox that is open, for the isolate [name], which is woken through
/// a pipe.
int _newInbox(String name) {
  final copy = _encode(name), inbox = _allocate(_inboxBytes);
  if (inbox == 0 || _pipe(inbox + _reading) != 0) {
    _freeCopy(copy);
    _free(inbox);
    throw OutOfMemoryError();
  }
  // The pipe gives two 32-bit numbers.
  final files = load64(inbox + _reading);
  store64(inbox + _reading, files & 0xffffffff);
  store64(inbox + _writing, files >> 32);
  store64(inbox + _first, 0);
  store64(inbox + _last, 0);
  store64(inbox + _state, _isOpen);
  store64(inbox + _name, copy);
  store64(inbox + _nativePorts, 0);
  store64(inbox + _shared, 0);
  _initLock(inbox, 0);
  return inbox;
}

/// The inbox that the isolate is given when it starts, or 0 for the first one.
int _givenInbox = 0;

/// The name of the isolate of [inbox], while it is running.
String? _nameOf(int inbox) {
  _lock(inbox);
  try {
    final name = load64(inbox + _name);
    final isOpen = load64(inbox + _state) & _isOpen != 0;
    return isOpen && name != 0 ? _decode(name, frees: false) as String : null;
  } finally {
    _unlock(inbox);
  }
}

/// Lets other isolates find that the port [number] of [inbox] is open, until
/// [_unshare] is called.
void _share(int inbox, int number) {
  final node = _allocate(16);
  if (node == 0) throw OutOfMemoryError();
  store64(node + 8, number);
  _lock(inbox);
  store64(node, load64(inbox + _shared));
  store64(inbox + _shared, node);
  _unlock(inbox);
}

void _unshare(int inbox, int number) {
  _lock(inbox);
  var link = inbox + _shared;
  for (var node = load64(link); node != 0; node = load64(link)) {
    if (load64(node + 8) == number) {
      store64(link, load64(node));
      _free(node);
      break;
    }
    link = node;
  }
  _unlock(inbox);
}

/// Whether the port [number] of [inbox] is open and shared. The lock of the
/// inbox is held.
bool _isShared(int inbox, int number) {
  for (var node = load64(inbox + _shared); node != 0; node = load64(node)) {
    if (load64(node + 8) == number) return true;
  }
  return false;
}

/// Lets C post to no port of [inbox], and other isolates make none of them
/// postable again.
void _closeToC(int inbox) {
  _lock(inbox);
  var shared = load64(inbox + _shared);
  store64(inbox + _shared, 0);
  _unlock(inbox);
  while (shared != 0) {
    final next = load64(shared);
    _free(shared);
    shared = next;
  }
  _removeNativePorts(inbox);
}

/// Lets [inbox] take no more messages, and frees those it has. Its memory is
/// kept for the ports of other isolates that refer to it.
void _closeInbox(int inbox) {
  _lock(inbox);
  var message = load64(inbox + _first);
  final name = load64(inbox + _name);
  var shared = load64(inbox + _shared);
  store64(inbox + _shared, 0);
  store64(inbox + _first, 0);
  store64(inbox + _last, 0);
  store64(inbox + _state, 0);
  store64(inbox + _name, 0);
  _unlock(inbox);
  // C may find the ports until then, but posts nothing to a closed inbox.
  _removeNativePorts(inbox);
  _closeFile(load64(inbox + _reading));
  _closeFile(load64(inbox + _writing));
  if (name != 0) _freeCopy(name);
  while (shared != 0) {
    final next = load64(shared);
    _free(shared);
    shared = next;
  }
  while (message != 0) {
    final next = load64(message + _nextMessage);
    _freeCopy(load64(message + _messageData));
    _free(message);
    message = next;
  }
}

/// Gives [data], a message for the port [port], to [inbox] to handle. It is
/// freed if the inbox no longer takes any.
/// The error of the last call of the system, which a signal makes 4.
int get _lastError => load32(_errorAddress());
const _interrupted = 4;

bool _post(int inbox, int port, int data) {
  // Made before the lock is held, so that failing leaves it free.
  final message = _allocate(_messageBytes);
  if (message == 0) {
    _freeCopy(data);
    throw OutOfMemoryError();
  }
  _lock(inbox);
  final state = load64(inbox + _state);
  if (state & _isOpen == 0) {
    _unlock(inbox);
    _free(message);
    _freeCopy(data);
    return false;
  }
  store64(message + _nextMessage, 0);
  store64(message + _messagePort, port);
  store64(message + _messageData, data);
  final last = load64(inbox + _last);
  store64(last == 0 ? inbox + _first : last + _nextMessage, message);
  store64(inbox + _last, message);
  if (state & _isWoken == 0) {
    store64(inbox + _state, state | _isWoken);
    // A write that a signal interrupts is made again; if it fails otherwise,
    // the next message tries again.
    while (_writePipe(load64(inbox + _writing), inbox + _state, 1) < 0) {
      if (_lastError != _interrupted) {
        store64(inbox + _state, state);
        break;
      }
    }
  }
  _unlock(inbox);
  return true;
}

/// A message that has come, with its place among timers.
final class _Arrived(final int number, final int port, final int data);

/// The messages of this isolate, and its ports.
final class _Inbox implements EventSource {
  static final _Inbox current = _Inbox(
    _givenInbox != 0 ? _givenInbox : _newInbox(_isolateName),
  );

  /// Where its messages come in.
  final int address;

  /// The messages that have come, the first ones first.
  final ListQueue<_Arrived> _arrived = ListQueue();

  /// The ports that are open, by their numbers.
  final Map<int, _RawReceivePortImpl> ports = {};

  /// How many ports keep the isolate going.
  int keepers = 0;

  /// The number of the control port, and the messages to it that have come,
  /// which are handled before all others and while the isolate is paused.
  int control = 0;
  final List<int> _controls = [];

  /// Memory for waiting.
  final int _waiting = _allocate(_pollBytes);

  _Inbox(this.address) {
    registerEvents(this);
    EventOrder.control = this;
    EventOrder.uncaught = _handleUncaught;
    EventOrder.firstMessage = () =>
        _arrived.isEmpty ? 0x7fffffffffffffff : _arrived.first.number;
  }

  /// A number for a new port, which no other port has.
  int newPort() {
    while (true) {
      final number = (randomBits() << 31 ^ randomBits()) & 0x3fffffffffffffff;
      if (number != 0 && !ports.containsKey(number)) return number;
    }
  }

  /// Gives [data] to the port [port] of this isolate, after what came before.
  void postHere(int port, int data) {
    if (port == control) {
      _controls.add(data);
    } else {
      _arrived.add(_Arrived(EventOrder.take(), port, data));
    }
  }

  /// What is done before the next message, once the isolate is not paused.
  final List<void Function()> _beforeNext = [];

  /// Does [action] before the next message.
  void beforeNext(void Function() action) => _beforeNext.add(action);

  bool get keepsAlive => keepers > 0;

  void _runControls() {
    _takeMessages();
    while (_controls.isNotEmpty) {
      _handleControl(_decode(_controls.removeAt(0)));
    }
  }

  int get happened {
    _runControls();
    if (EventOrder.isPaused) return 0;
    final limit = EventOrder.firstTimer();
    var count = 0;
    while (count < _arrived.length &&
        _arrived.elementAt(count).number < limit) {
      count++;
    }
    return _beforeNext.length + count;
  }

  bool runOne() {
    if (EventOrder.isPaused) return false;
    if (_beforeNext.isNotEmpty) {
      _beforeNext.removeAt(0)();
      return true;
    }
    if (_arrived.isEmpty || _arrived.first.number > EventOrder.firstTimer()) {
      return false;
    }
    final message = _arrived.removeFirst();
    if (!ports.containsKey(message.port)) {
      // As officially, what C posted is made before it is dropped, so that
      // its external data is given up once that is collected.
      if (message.data & _fromC != 0) {
        try {
          _decode(message.data);
        } catch (_) {}
      } else {
        _freeCopy(message.data);
      }
      // Another isolate may have let C post to it after it was closed.
      _removeNativePorts(address, number: message.port);
      return true;
    }
    final value = _decode(message.data);
    // Making the copy runs code, such as hashCode, which can close the port.
    final handler = ports[message.port]?._handler;
    if (handler != null) handler(value);
    return true;
  }

  void wait(int microseconds) {
    store32(_waiting, load64(address + _reading));
    store32(_waiting + 4, _pollIn);
    final milliseconds = microseconds < 0 ? -1 : (microseconds + 999) ~/ 1000;
    _poll(_waiting, 1, milliseconds);
  }

  void end() {}

  /// Ends what this isolate takes.
  void close() {
    for (final message in _arrived) {
      _freeCopy(message.data);
    }
    _controls.forEach(_freeCopy);
    _arrived.clear();
    _controls.clear();
    _closeInbox(address);
    _free(_waiting);
  }

  /// Moves what other isolates gave to [_arrived].
  void _takeMessages() {
    if (load64(address + _first) == 0) return;
    _lock(address);
    var message = load64(address + _first);
    store64(address + _first, 0);
    store64(address + _last, 0);
    final state = load64(address + _state);
    if (state & _isWoken != 0) {
      store64(address + _state, state & ~_isWoken);
      _readPipe(load64(address + _reading), _waiting, 1);
    }
    _unlock(address);
    while (message != 0) {
      final next = load64(message + _nextMessage);
      postHere(load64(message + _messagePort), load64(message + _messageData));
      _free(message);
      message = next;
    }
  }
}

/// Sends [message] to the port [port] of [inbox].
bool _send(int inbox, int port, Object? message) =>
    _sending(inbox, port, message)();

/// Copies [message] for the port [port] of [inbox], and gives what sends the
/// copy, which gives whether it was taken. A message that cannot be sent
/// throws here, before anything is sent.
bool Function() _sending(int inbox, int port, Object? message) {
  if (inbox & _nativeInbox != 0) {
    // The entry and what sends it are made before the message is copied,
    // which consumes its transferables, so that failing to make them consumes
    // nothing.
    final entry = _allocate(_messageBytes);
    if (entry == 0) throw OutOfMemoryError();
    var data = 0;
    final bool Function() send;
    try {
      send = () => _sendToNative(port, inbox, data, entry);
      data = _ToC().encode(message);
    } catch (_) {
      _free(entry);
      rethrow;
    }
    return send;
  }
  final data = _encode(message);
  return () {
    final here = _Inbox.current;
    if (inbox == 0) {
      // A port that C knew of no isolate for.
      _freeCopy(data);
      return false;
    }
    if (inbox != here.address) return _post(inbox, port, data);
    here.postHere(port, data);
    return true;
  };
}

/// A number that no other capability is likely to have.
int _newCapability() => (randomBits() << 32 | randomBits()) & ~(1 << 63);
