part of 'changes.dart';

final _services = DynamicLibrary.open(
  '/System/Library/Frameworks/CoreServices.framework/CoreServices',
);
final _create = _services
    .lookupFunction<
      IntPtr Function(IntPtr, IntPtr, IntPtr, IntPtr, Int64, Double, Uint32),
      int Function(int, int, int, int, int, double, int)
    >('FSEventStreamCreate');
final _schedule = _services
    .lookupFunction<
      Void Function(IntPtr, IntPtr, IntPtr),
      void Function(int, int, int)
    >('FSEventStreamScheduleWithRunLoop');
final _unschedule = _services
    .lookupFunction<
      Void Function(IntPtr, IntPtr, IntPtr),
      void Function(int, int, int)
    >('FSEventStreamUnscheduleFromRunLoop');
final _invalidate = _services
    .lookupFunction<Void Function(IntPtr), void Function(int)>(
      'FSEventStreamInvalidate',
    );
final _start = _services
    .lookupFunction<Uint8 Function(IntPtr), int Function(int)>(
      'FSEventStreamStart',
    );
final _flush = _services
    .lookupFunction<Void Function(IntPtr), void Function(int)>(
      'FSEventStreamFlushSync',
    );
final _end = _services
    .lookupFunction<Void Function(IntPtr), void Function(int)>(
      'FSEventStreamStop',
    );
final _release = _services
    .lookupFunction<Void Function(IntPtr), void Function(int)>(
      'FSEventStreamRelease',
    );

/// What the flags of an event say, as constants of `FSEvents.h`.
abstract final class _Flag() {
  static const int created = 0x100;
  static const int removed = 0x200;
  static const int renamed = 0x800;
  static const int modified = 0x1000;
  static const int attributes = 0x6400;
  static const int extendedAttributes = 0x8000;
  static const int isDirectory = 0x20000;
}

/// The events of a file or a tree of directories.
final class _EventStream(
  final ChangeListener _listener,

  /// The path without links, as events have it.
  final String _root, {
  required final bool isDirectory,
  required final bool isRecursive,
}) {
  this {
    _all[_number] = this;
    final paths = cf.makeArray([cf.makeString(_root)]);
    // Of the context only the number is of use.
    final context = Bytes(40)..set64(8, _number);
    const sinceNow = -1;
    const isPrompt = 0x2;
    const watchesRoot = 0x4;
    const tellsFiles = 0x10;
    _stream = _create(
      0,
      _callback,
      addressOf(context),
      paths,
      sinceNow,
      0.01,
      isPrompt | watchesRoot | tellsFiles,
    );
    cf.release(paths);
    _RunLoop.instance.add(this);
    _start(_stream);
    // What the system has kept from before the watch.
    _flush(_stream);
    _events.clear();
  }

  static final _all = <int, _EventStream>{};
  static var _count = 0;
  final int _number = ++_count;
  late final int _stream;

  /// When the watch began, in the time of files.
  final int _began = DateTime.now().microsecondsSinceEpoch;

  /// The events that nobody was told of.
  var _events = <(String, int)>[];

  /// The files whose arrival was told. Their later events have the flags of the
  /// earlier ones too.
  final _known = <String, FileStatus>{};

  void schedule(int loop) => _schedule(_stream, loop, _RunLoop.mode);
  void unschedule(int loop) => _unschedule(_stream, loop, _RunLoop.mode);

  void stop() {
    if (_all.remove(_number) == null) return;
    _RunLoop.instance.remove(this);
    _end(_stream);
    _invalidate(_stream);
    _release(_stream);
  }

  static final int _callback =
      Pointer.fromFunction<
            Void Function(IntPtr, IntPtr, IntPtr, IntPtr, IntPtr, IntPtr)
          >(_take)
          .address;

  static void _take(
    int stream,
    int number,
    int count,
    int paths,
    int flags,
    int ids,
  ) {
    final events = _all[number]!._events;
    for (var i = 0; i < count; i++) {
      events.add((textAt(loadInt64(paths + 8 * i)), loadUint32(flags + 4 * i)));
    }
  }

  /// Tells the listener what the events since the last time mean.
  void tell() {
    final events = _events;
    _events = [];
    for (var i = 0; i < events.length; i++) {
      final (path, flags) = events[i];
      final status = FileStatus.ofPath(toCString(path), followsLinks: false);
      if (path == _root && status == null) return _endWith(flags);
      final name = _nameOf(path);
      if (name == null) continue;
      if (status != null) {
        _tellPresent(name, flags, status);
      } else if (i + 1 < events.length && _isMove(flags)) {
        final (next, nextFlags) = events[i + 1];
        // Both names of a file that moved follow each other.
        final target = _nameOf(next);
        final moved = nextFlags & _Flag.renamed == 0 || target == null
            ? null
            : FileStatus.ofPath(toCString(next), followsLinks: false);
        if (moved == null) {
          _tellGone(name, flags);
        } else {
          _known.remove(name);
          _known[target!] = moved;
          _tell(.move, name, flags, target);
          i++;
        }
      } else {
        _tellGone(name, flags);
      }
    }
  }

  static bool _isMove(int flags) =>
      flags & (_Flag.renamed | _Flag.removed) == _Flag.renamed;

  void _endWith(int flags) {
    _tell(_isMove(flags) ? .move : .delete, '', flags);
    if (!_all.containsKey(_number)) return;
    stop();
    _listener.onEnd();
    runTasks();
  }

  /// [path] from the root on, or null if nobody asked for it.
  String? _nameOf(String path) {
    if (path == _root) return '';
    final start = _root == '/' ? 1 : _root.length + 1;
    final name = path.substring(start);
    return !isRecursive && name.contains('/') ? null : name;
  }

  void _tellPresent(String name, int flags, FileStatus status) {
    final isKnown = _known[name]?.isSame(status) ?? false;
    if (!isKnown) {
      // The flags may be about what came before the watch.
      final isNew =
          flags & _Flag.created != 0 && _isSince(status.created) ||
          flags & _Flag.renamed != 0;
      if (isNew && name.isNotEmpty) {
        _known[name] = status;
        _tell(.create, name, flags);
      }
    }
    if (flags & _Flag.modified != 0) {
      _tell(.content, name, flags);
    } else if (flags & _Flag.attributes != 0 ||
        // The system gives each new file some of its own.
        flags & (_Flag.extendedAttributes | _Flag.created) ==
            _Flag.extendedAttributes) {
      _tell(.attributes, name, flags);
    }
  }

  /// Whether [time] of a file is after the watch began. Some file systems only
  /// keep whole seconds.
  bool _isSince(int time) {
    const second = 1000000;
    return time >= (time % second == 0 ? _began - _began % second : _began);
  }

  void _tellGone(String name, int flags) {
    _known.remove(name);
    _tell(_isMove(flags) ? .move : .delete, name, flags);
  }

  void _tell(ChangeKind kind, String name, int flags, [String? destination]) {
    // The listener may have stopped at an earlier change.
    if (!_all.containsKey(_number)) return;
    _listener.onChange(
      Change(
        kind,
        name,
        isDirectory: name.isEmpty
            ? isDirectory
            : flags & _Flag.isDirectory != 0,
        destination: destination,
      ),
    );
    runTasks();
  }
}
