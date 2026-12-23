/// Waits for descriptors, processes and signals: with a kqueue on macOS, an
/// epoll on Linux and a completion port on Windows.
library;

import 'package:dartc_libraries/event_loop.dart';
import 'package:dartc_libraries/system/system.dart';

/// Whoever waits for the descriptor [file].
@pragma('vm:isolate-unsendable')
abstract class Watcher(final int file) {
  /// The place in the list of the poller, or -1 while it does not wait.
  var _slot = -1;
  var _reads = false;
  var _writes = false;
  late final _ready = _Ready(this);

  /// Whether what can be read may be the end or an error, and not bytes alone.
  bool get isMaybeOver => _isMaybeOver;
  var _isMaybeOver = true;

  /// Whether the program goes on as long as this waits.
  bool get keepsRunning => true;

  /// Says what to wait for from now on.
  void watch({required bool forReading, required bool forWriting}) =>
      _Poller.instance._update(this, forReading, forWriting);

  /// Ends the wait, which must come before the descriptor is closed.
  void unwatch() => watch(forReading: false, forWriting: false);

  /// There is something to read, or the other side is gone.
  void onReadable();
  void onWritable();
}

/// Waits until [queue] has an event or something that a queue cannot wait for
/// happened, but no longer than [nanoseconds] unless it is negative. A function
/// and no class, since only a program that names one has its code.
typedef SharedWait = void Function(int queue, int nanoseconds);

/// Lets [wait] do the waiting of the program, which goes on until
/// [endSharedWait].
void beginSharedWait(SharedWait wait) => _Poller.instance
  .._shared = wait
  ..begin();

void endSharedWait() => _Poller.instance
  .._shared = null
  ..end();

/// Keeps the program waiting for events until [letProgramEnd].
void holdProgram() => _Poller.instance.begin();

void letProgramEnd() => _Poller.instance.end();

final class _Poller._() extends EventSource {
  static final instance = () {
    final poller = _Poller._();
    eventSource = poller;
    return poller;
  }();

  late final _queue = openPoller();
  final _watchers = <Watcher?>[];
  final _free = <int>[];

  /// The slots that became free while events were handled, some of which may be
  /// for them still.
  final _released = <int>[];

  final _events = PollerEvents(64);

  SharedWait? _shared;

  void _update(Watcher watcher, bool reads, bool writes) {
    if (reads == watcher._reads && writes == watcher._writes) return;
    final isActive = reads || writes;
    if (watcher._slot < 0) {
      if (!isActive) return;
      if (_free.isEmpty) {
        watcher._slot = _watchers.length;
        _watchers.add(watcher);
      } else {
        _watchers[watcher._slot = _free.removeLast()] = watcher;
      }
      if (watcher.keepsRunning) begin();
    }
    final slot = watcher._slot;
    if (!isActive) {
      _watchers[slot] = null;
      _released.add(slot);
      watcher._slot = -1;
      watcher._ready.cancel();
      if (watcher.keepsRunning) end();
    }
    final isWatched = changePoller(
      _queue,
      watcher.file,
      slot,
      wasReading: watcher._reads,
      wasWriting: watcher._writes,
      forReading: reads,
      forWriting: writes,
    );
    watcher
      .._reads = reads
      .._writes = writes;
    // What the system cannot wait for, such as /dev/null, is always ready.
    if (!isWatched && isActive) watcher._ready.wait();
  }

  @override
  void poll(int nanoseconds) {
    final shared = _shared;
    shared?.call(_queue, nanoseconds);
    final count = _events.wait(_queue, shared == null ? nanoseconds : 0);
    for (var i = 0; i < count; i++) {
      final (slot, isReadable, isWritable, isOver) = _events.at(i);
      if (isReadable) {
        if (_watchers[slot] case final watcher? when watcher._reads) {
          watcher
            .._isMaybeOver = isOver
            ..onReadable();
          runTasks();
        }
      }
      if (isWritable) {
        if (_watchers[slot] case final watcher? when watcher._writes) {
          watcher.onWritable();
          runTasks();
        }
      }
    }
    _free.addAll(_released);
    _released.clear();
  }
}

/// Tells a watcher that its descriptor is ready as long as it waits, but lets
/// others have their turn each time.
final class _Ready(final Watcher _watcher) extends Alarm {
  void wait() {
    if (!isSet) set(0);
  }

  @override
  void ring() {
    if (_watcher._reads) _watcher.onReadable();
    if (_watcher._writes) _watcher.onWritable();
    if (_watcher._reads || _watcher._writes) wait();
  }
}
