// Messages between isolates, in memory that all of them can reach.
// formal/tla/Inbox.tla models the locking, wakeup and close protocol.
import 'dart:_heap/layout.dart'
    show Inbox, InboxMessage, NativeInbox, NativePorts;
import 'dart:collection' show ListQueue;
import 'dart:_heap/machine.dart' show load32, load64, store32, store64;
import 'dart:_heap/objects.dart'
    show
        canReceiveNativeMessages,
        immediateKillAddress,
        immediateKillPending,
        pollsImmediateKill,
        randomBits,
        registerEvents;
import 'dart:_internal' show EventOrder, EventSource;
import 'dart:ffi' show Int32, Int64, Native, Void;

@Native<Int64 Function(Int64)>(symbol: 'malloc')
external int _allocate(int bytes);

@Native<Void Function(Int64)>(symbol: 'free')
external void _free(int address);

@Native<Int32 Function(Int64, Int64)>(symbol: 'pthread_mutex_init')
external int _initLock(int lock, int attributes);

@Native<Int32 Function(Int64)>(symbol: 'pthread_mutex_destroy')
external int _destroyLock(int lock);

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

// The lock of an inbox guards all but the reading end of its pipe. When the
// program polls for being killed, the inbox has where to note that after it.
const _interruptAddress = Inbox.bytes;

/// What `poll` reads and writes: a file and what it waits for, then what
/// happened.
const _pollBytes = 8, _pollIn = 1;

/// Makes an inbox that is open, for the isolate [name], which is woken through
/// a pipe.
int _newInbox(String name) {
  final encoder = _Encoder(), copy = encoder.encode(name);
  final bytes = pollsImmediateKill() ? Inbox.bytes + 8 : Inbox.bytes;
  final inbox = _allocate(bytes);
  if (inbox == 0 || _pipe(inbox + Inbox.reading) != 0) {
    _freeCopy(copy);
    _free(inbox);
    throw OutOfMemoryError();
  }
  // The pipe gives two 32-bit numbers.
  final files = load64(inbox + Inbox.reading);
  store64(inbox + Inbox.reading, files & 0xffffffff);
  store64(inbox + Inbox.writing, files >> 32);
  store64(inbox + Inbox.first, 0);
  store64(inbox + Inbox.last, 0);
  store64(inbox + Inbox.state, Inbox.isOpen);
  store64(inbox + Inbox.name, copy);
  store64(inbox + Inbox.nameBytes, encoder._end);
  if (pollsImmediateKill()) store64(inbox + _interruptAddress, 0);
  _initLock(inbox, 0);
  return inbox;
}

/// This isolate’s inbox, or zero before the first one opens or after close.
int _givenInbox = 0;

/// Copies the encoded name while the registry pins it. Decoding can run
/// native finalizers that post to ports, so it runs after releasing the lock.
String? _nameOf(int controlPort) {
  final ports = nativePorts();
  _lock(ports);
  final inbox = _inboxOf(controlPort);
  if (inbox == 0 || inbox & NativeInbox.tag != 0) {
    _unlock(ports);
    return null;
  }
  final size = load64(inbox + Inbox.nameBytes), copy = _allocate(size);
  if (copy != 0) _copyBytes(copy, load64(inbox + Inbox.name), size);
  _unlock(ports);
  if (copy == 0) throw OutOfMemoryError();
  return _decode(copy) as String;
}

/// A sender holds the registry lock until it holds the inbox lock. Once its
/// ports are withdrawn, taking the inbox lock drains every admitted sender.
void _closeInbox(int inbox) {
  _unshare(inbox);
  _lock(inbox);
  var message = load64(inbox + Inbox.first);
  if (pollsImmediateKill()) {
    // A failed spawn may close an inbox before an isolate binds its hint.
    final hint = load64(inbox + _interruptAddress);
    if (hint != 0) store64(hint, 0);
  }
  _unlock(inbox);
  _closeFile(load64(inbox + Inbox.reading));
  _closeFile(load64(inbox + Inbox.writing));
  _freeCopy(load64(inbox + Inbox.name));
  _destroyLock(inbox);
  _free(inbox);
  while (message != 0) {
    final next = load64(message + InboxMessage.next);
    _freeCopy(load64(message + InboxMessage.data));
    _free(message);
    message = next;
  }
}

/// The error of the last call of the system, which a signal makes 4.
int get _lastError => load32(_errorAddress());
const _interrupted = 4;

/// Resolves the number anew after encoding, even when a port outlives its owner.
bool _post(int port, int data, bool interrupt) {
  // Made before the lock is held, so that failing leaves it free.
  final message = _allocate(InboxMessage.bytes);
  if (message == 0) {
    _freeCopy(data);
    throw OutOfMemoryError();
  }
  final ports = nativePorts();
  _lock(ports);
  final inbox = _inboxOf(port);
  if (inbox == 0 || inbox & NativeInbox.tag != 0) {
    _unlock(ports);
    _free(message);
    _freeCopy(data);
    return false;
  }
  _lock(inbox);
  _unlock(ports);
  store64(message + InboxMessage.next, 0);
  store64(message + InboxMessage.port, port);
  store64(message + InboxMessage.data, data);
  final last = load64(inbox + Inbox.last);
  store64(last == 0 ? inbox + Inbox.first : last + InboxMessage.next, message);
  store64(inbox + Inbox.last, message);
  if (pollsImmediateKill() && interrupt) {
    store64(load64(inbox + _interruptAddress), 1);
  }
  final state = load64(inbox + Inbox.state);
  if (state & Inbox.isWoken == 0) {
    store64(inbox + Inbox.state, state | Inbox.isWoken);
    // A write that a signal interrupts is made again; if it fails otherwise,
    // the next message tries again.
    while (_writePipe(load64(inbox + Inbox.writing), inbox + Inbox.state, 1) <
        0) {
      if (_lastError != _interrupted) {
        store64(inbox + Inbox.state, state);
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
    if (pollsImmediateKill()) {
      store64(address + _interruptAddress, immediateKillAddress());
    }
    _givenInbox = address;
    registerEvents(this);
    EventOrder.control = this;
    EventOrder.uncaught = _handleUncaught;
    EventOrder.firstMessage = () =>
        _arrived.isEmpty ? 0x7fffffffffffffff : _arrived.first.number;
  }

  /// Port IDs start at a random process-wide point and do not repeat before
  /// cycling through all 62-bit positive values. C native ports have bit 62 set.
  int newPort() {
    final ports = nativePorts();
    _lock(ports);
    final previous = load64(ports + NativePorts.lastIsolate);
    final next = previous == 0
        ? (randomBits() << 31 ^ randomBits()) & 0x3fffffffffffffff
        : (previous + 1) & 0x3fffffffffffffff;
    final number = next == 0 ? 1 : next;
    store64(ports + NativePorts.lastIsolate, number);
    _unlock(ports);
    return number;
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
      if (canReceiveNativeMessages() &&
          message.data & InboxMessage.fromC != 0) {
        try {
          _decode(message.data);
        } catch (_) {}
      } else {
        _freeCopy(message.data);
      }
      return true;
    }
    final value = _decode(message.data);
    // Making the copy runs code, such as hashCode, which can close the port.
    final handler = ports[message.port]?._handler;
    if (handler != null) handler(value);
    return true;
  }

  void wait(int microseconds) {
    store32(_waiting, load64(address + Inbox.reading));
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
    _givenInbox = 0;
    _closeInbox(address);
    _free(_waiting);
  }

  /// Moves what other isolates gave to [_arrived].
  void _takeMessages() {
    if ((!pollsImmediateKill() || !immediateKillPending()) &&
        load64(address + Inbox.first) == 0) {
      return;
    }
    _lock(address);
    var message = load64(address + Inbox.first);
    store64(address + Inbox.first, 0);
    store64(address + Inbox.last, 0);
    final state = load64(address + Inbox.state);
    store64(address + Inbox.state, state & ~Inbox.isWoken);
    if (pollsImmediateKill()) store64(immediateKillAddress(), 0);
    if (state & Inbox.isWoken != 0) {
      _readPipe(load64(address + Inbox.reading), _waiting, 1);
    }
    _unlock(address);
    while (message != 0) {
      final next = load64(message + InboxMessage.next);
      postHere(
        load64(message + InboxMessage.port),
        load64(message + InboxMessage.data),
      );
      _free(message);
      message = next;
    }
  }
}

/// Copies [message] for [port] and gives what sends it. Validation happens
/// before Isolate.exit closes any of the sender's ports.
bool Function() _sending(
  int port,
  Object? message, {
  bool native = false,
  bool interrupt = false,
}) {
  if (canReceiveNativeMessages() && native) {
    // The entry and what sends it are made before the message is copied,
    // which consumes its transferables, so that failing to make them consumes
    // nothing.
    final entry = _allocate(InboxMessage.bytes);
    if (entry == 0) throw OutOfMemoryError();
    var data = 0;
    final bool Function() send;
    try {
      send = () => _sendToNative(port, data, entry);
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
    // Every control, including one sent to ourselves, has one FIFO order.
    if (port != here.control && here.ports.containsKey(port)) {
      here.postHere(port, data);
      return true;
    }
    return _post(port, data, interrupt);
  };
}

/// A number that no other capability is likely to have.
int _newCapability() => (randomBits() << 32 | randomBits()) & ~(1 << 63);

/// A concurrent writer only sets the hint. Taking the inbox lock then consumes
/// the messages in order, including listeners registered before the kill.
void _pollImmediateKill() {
  if (immediateKillPending()) _handleImmediateKill();
}

void _handleImmediateKill() => _Inbox.current._runControls();
