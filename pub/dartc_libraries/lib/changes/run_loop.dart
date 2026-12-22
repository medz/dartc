part of 'changes.dart';

final _current = cf.foundation
    .lookupFunction<IntPtr Function(), int Function()>('CFRunLoopGetCurrent');
final _run = cf.foundation
    .lookupFunction<
      Int32 Function(IntPtr, Double, Uint8),
      int Function(int, double, int)
    >('CFRunLoopRunInMode');
final _addSource = cf.foundation
    .lookupFunction<
      Void Function(IntPtr, IntPtr, IntPtr),
      void Function(int, int, int)
    >('CFRunLoopAddSource');
final _removeSource = cf.foundation
    .lookupFunction<
      Void Function(IntPtr, IntPtr, IntPtr),
      void Function(int, int, int)
    >('CFRunLoopRemoveSource');
final _makeDescriptor = cf.foundation
    .lookupFunction<
      IntPtr Function(IntPtr, Int32, Uint8, IntPtr, IntPtr),
      int Function(int, int, int, int, int)
    >('CFFileDescriptorCreate');
final _makeDescriptorSource = cf.foundation
    .lookupFunction<
      IntPtr Function(IntPtr, IntPtr, IntPtr),
      int Function(int, int, int)
    >('CFFileDescriptorCreateRunLoopSource');
final _enable = cf.foundation
    .lookupFunction<Void Function(IntPtr, UintPtr), void Function(int, int)>(
      'CFFileDescriptorEnableCallBacks',
    );

/// The run loop of the thread, through which macOS tells of changes without
/// another thread. It waits for the queue of the program too.
final class _RunLoop() implements SharedWait {
  static final instance = _RunLoop();

  static final int mode = cf.constant(cf.foundation, 'kCFRunLoopDefaultMode');

  /// The loop that has the streams, or 0.
  int _loop = 0;
  final _streams = <_EventStream>[];

  /// The source that wakes the loop for the queue, or 0.
  int _queue = 0;

  void add(_EventStream stream) {
    if (_streams.isEmpty) SharedWait.begin(this);
    _enter();
    _streams.add(stream);
    stream.schedule(_loop);
  }

  void remove(_EventStream stream) {
    _streams.remove(stream);
    if (_streams.isEmpty) SharedWait.end();
  }

  /// Moves to the loop of this thread, which may be another one each time that
  /// the program goes on.
  void _enter() {
    final loop = _current();
    if (loop == _loop) return;
    if (_loop != 0) {
      for (final stream in _streams) {
        stream.unschedule(_loop);
      }
      cf.release(_loop);
    }
    _loop = cf.retain(loop);
    for (final stream in _streams) {
      stream.schedule(loop);
    }
  }

  @override
  void wait(int queue, int nanoseconds) {
    _enter();
    if (_queue == 0) _queue = _makeDescriptor(0, queue, 0, _nothing, 0);
    final source = _makeDescriptorSource(0, _queue, 0);
    _addSource(_loop, source, mode);
    const reading = 1;
    _enable(_queue, reading);
    const forever = 1e9;
    _run(mode, nanoseconds < 0 ? forever : nanoseconds / 1e9, 1);
    _removeSource(_loop, source, mode);
    cf.release(source);
    for (final stream in _streams.toList()) {
      stream.tell();
    }
  }

  /// The queue is looked at after every wait.
  static final int _nothing =
      Pointer.fromFunction<Void Function(IntPtr, UintPtr, IntPtr)>(_ignore)
          .address;
  static void _ignore(int descriptor, int types, int info) {}
}
