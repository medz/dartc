/// Waits for descriptors, processes and signals: with a kqueue on macOS, an
/// epoll on Linux and a completion port on Windows.
library;

import 'package:dartc_libraries/event_loop.dart';
import 'package:dartc_libraries/primitives.dart' show isDarwin;
import 'package:dartc_libraries/system/system.dart';

/// Whoever waits for the descriptor [file].
@pragma('vm:isolate-unsendable')
abstract class Watcher(final int file) {
  /// The place in the list of the poller, or -1 while it does not wait.
  var _slot = -1;

  /// What it waits for, and what the queue knows of that.
  var _reads = false;
  var _writes = false;
  var _heldReads = false;
  var _heldWrites = false;
  bool get _isHeld => _heldReads || _heldWrites;

  /// Whether the system cannot wait for that. Such a descriptor, as that of
  /// /dev/null, is always ready.
  var _isRefused = false;

  /// Whether the poller has to compare the two before its next wait.
  var _isChanged = false;

  late final _ready = _Ready(this);

  /// Whether what can be read may be the end or an error, and not bytes alone.
  bool get isMaybeOver => _isMaybeOver;
  var _isMaybeOver = true;

  /// Whether the program goes on as long as this waits.
  bool get keepsRunning => true;

  /// Says what to wait for from now on.
  void watch({required bool forReading, required bool forWriting}) =>
      _Poller.instance._change(this, forReading, forWriting);

  /// Has [onReadable] called after the next look at the queue, which does not
  /// wait. The descriptor itself needs nothing to read for that.
  void readAgain() => _Poller.instance._again = this;

  /// Ends the wait before others close the descriptor.
  void unwatch() => _Poller.instance._leave(this);

  /// Ends the wait and closes the descriptor.
  void close() {
    _Poller.instance._leave(this, closes: true);
    closeFile(file);
  }

  /// Handles what is there already, before the queue hears of this at all: to
  /// look costs one call, and to have a place there three. False if there is
  /// nothing, so that it has to wait.
  bool look() => false;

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

/// Ends all that this isolate waits for.
void closePoller() {
  if (_opened >= 0) closeFile(_opened);
}

/// The queue, which only a wait or a change that it hears of opens. No object
/// has it, since [closePoller] also runs when none can be used.
var _opened = -1;
int get _queue => _opened < 0 ? _opened = openPoller() : _opened;

final class _Poller._() extends EventSource {
  static final instance = () {
    final poller = _Poller._();
    eventSource = poller;
    return poller;
  }();

  final _watchers = <Watcher?>[];
  final _free = <int>[];

  /// The slots that became free while events were handled, some of which may be
  /// for them still.
  final _released = <int>[];

  final _events = PollerEvents(64);

  SharedWait? _shared;

  /// Who has more to read that the queue does not know of.
  Watcher? _again;

  /// Those that changed since the last wait. Much of that changes again before
  /// the next, of which the system hears nothing.
  var _changed = <Watcher>[];

  /// The empty list that takes its place while its watchers have their turn.
  var _nextChanged = <Watcher>[];

  /// How many the queue knows.
  var _held = 0;

  void _change(Watcher watcher, bool reads, bool writes) {
    if (reads == watcher._reads && writes == watcher._writes) return;
    final wasActive = watcher._reads || watcher._writes;
    final isActive = reads || writes;
    watcher
      .._reads = reads
      .._writes = writes;
    if (isActive != wasActive && watcher.keepsRunning) {
      isActive ? begin() : end();
    }
    if (!isActive) {
      watcher._ready.cancel();
    } else if (watcher._isRefused) {
      watcher._ready.wait();
    }
    if (watcher._slot < 0) {
      if (_free.isEmpty) {
        watcher._slot = _watchers.length;
        _watchers.add(watcher);
      } else {
        _watchers[watcher._slot = _free.removeLast()] = watcher;
      }
    }
    if (watcher._isChanged) return;
    watcher._isChanged = true;
    _changed.add(watcher);
  }

  /// A queue of macOS forgets a descriptor that the program closes. One of
  /// Linux keeps it as long as another program has it open too.
  void _leave(Watcher watcher, {bool closes = false}) {
    _change(watcher, false, false);
    if (isDarwin) {
      if (!closes) return;
      _hold(watcher, false, false);
    }
    _settle(watcher);
  }

  /// Notes what the queue knows of [watcher] from now on.
  void _hold(Watcher watcher, bool reads, bool writes) {
    if (watcher._isHeld) _held--;
    watcher
      .._heldReads = reads
      .._heldWrites = writes;
    if (watcher._isHeld) _held++;
  }

  /// Tells the queue what changed.
  void _settle(Watcher watcher) {
    final Watcher(:file, _slot: slot, _reads: reads, _writes: writes) = watcher;
    if (slot < 0) return;
    if (reads != watcher._heldReads || writes != watcher._heldWrites) {
      final isWatched = _events.change(
        _queue,
        file,
        slot,
        wasReading: watcher._heldReads,
        wasWriting: watcher._heldWrites,
        forReading: reads,
        forWriting: writes,
      );
      _hold(watcher, reads, writes);
      if (!isWatched) _refuse(watcher);
    }
    if (reads || writes) return;
    _watchers[slot] = null;
    _released.add(slot);
    watcher
      .._slot = -1
      .._isRefused = false;
  }

  @override
  void poll(int nanoseconds) {
    final shared = _shared;
    if (shared == null) {
      _handle(nanoseconds);
    } else {
      // It waits for what the queue knows already.
      if ((_changed.isNotEmpty || _again != null) && _handle(0)) return;
      shared(_queue, nanoseconds);
      _handle(0);
    }
  }

  /// Handles the events that come within [nanoseconds]. False if there is none.
  bool _handle(int nanoseconds) {
    _free.addAll(_released);
    _released.clear();
    var isReady = false, isHandled = false;
    // Whatever a look changes has its turn after the events of the others.
    final changed = _changed;
    _changed = _nextChanged;
    for (final watcher in changed) {
      watcher._isChanged = false;
      if (!watcher._isHeld &&
          (watcher._reads || watcher._writes) &&
          watcher.look()) {
        isHandled = true;
        runTasks();
      }
      if (!watcher._isChanged) _settle(watcher);
      isReady = isReady || watcher._ready.isSet;
    }
    _nextChanged = changed..clear();
    final again = _again;
    _again = null;
    // Nobody else can have an event.
    if (isHandled && again == null && _held == 0 && !_events.hasChanges) {
      return true;
    }
    final count = _events.wait(
      _queue,
      isReady || isHandled || again != null ? 0 : nanoseconds,
    );
    for (var i = 0; i < count; i++) {
      final (slot, isReadable, isWritable, isOver) = _events.at(i);
      if (_events.isRefused(i)) {
        if (_watchers[slot] case final watcher?) _refuse(watcher);
        continue;
      }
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
    if (again != null) {
      again.onReadable();
      runTasks();
    }
    return count > 0 || isHandled || again != null;
  }

  void _refuse(Watcher watcher) {
    if (!watcher._reads && !watcher._writes) return;
    watcher._isRefused = true;
    watcher._ready.wait();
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
