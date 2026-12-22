part of 'io.dart';

/// A change that [FileSystemEntity.watch] found.
sealed class FileSystemEvent._(
  /// The constant for the kind of the change.
  final int type,

  /// What changed.
  final String path,

  /// Whether that is a directory.
  final bool isDirectory,
) {
  // What `watch` can be asked for.
  static const int create = 1 << 0;
  static const int modify = 1 << 1;
  static const int delete = 1 << 2;
  static const int move = 1 << 3;
  static const int all = create | modify | delete | move;
}

final class FileSystemCreateEvent(String path, bool isDirectory)
    extends FileSystemEvent {
  this : super._(FileSystemEvent.create, path, isDirectory);

  @override
  String toString() => "FileSystemCreateEvent('$path')";
}

final class FileSystemModifyEvent(
  String path,
  bool isDirectory,

  /// Whether the content changed, not the attributes alone.
  final bool contentChanged,
) extends FileSystemEvent {
  this : super._(FileSystemEvent.modify, path, isDirectory);

  @override
  String toString() =>
      "FileSystemModifyEvent('$path', contentChanged=$contentChanged)";
}

final class FileSystemDeleteEvent(String path, bool isDirectory)
    extends FileSystemEvent {
  this : super._(FileSystemEvent.delete, path, isDirectory);

  @override
  @Deprecated('always false for FileSystemDeleteEvent')
  bool get isDirectory => false;

  @override
  String toString() => "FileSystemDeleteEvent('$path')";
}

final class FileSystemMoveEvent(
  String path,
  bool isDirectory,

  /// The new path, or null if the system does not tell.
  final String? destination,
) extends FileSystemEvent {
  this : super._(FileSystemEvent.move, path, isDirectory);

  @override
  String toString() =>
      "FileSystemMoveEvent('$path'"
      "${destination == null ? '' : ", '$destination'"})";
}

Stream<FileSystemEvent> _watch(String path, int events, bool recursive) {
  if (recursive && !system.isDarwin) {
    throw UnsupportedError('Linux does not watch directories recursively');
  }
  return _ChangeWatcher(path, events, recursive)._controller.stream;
}

/// Watches while somebody listens.
final class _ChangeWatcher(
  final String _path,
  final int _events,
  final bool _recursive,
) extends ChangeListener {
  late final _controller = StreamController<FileSystemEvent>.broadcast(
    onListen: _start,
    onCancel: () => _stop?.call(),
  );
  void Function()? _stop;

  void _start() {
    try {
      _stop = watchChanges(toCString(_path), this, isRecursive: _recursive);
    } on WatchFailure catch (failure) {
      _controller
        ..addError(_failure(failure.code, 'Cannot watch', _path))
        ..close();
    }
  }

  @override
  void onChange(Change change) {
    final path = _pathOf(change.path);
    final isDirectory = change.isDirectory;
    final FileSystemEvent event = switch (change.kind) {
      .create => FileSystemCreateEvent(path, isDirectory),
      .content => FileSystemModifyEvent(path, isDirectory, true),
      .attributes => FileSystemModifyEvent(path, isDirectory, false),
      .delete => FileSystemDeleteEvent(path, isDirectory),
      .move => FileSystemMoveEvent(
        path,
        isDirectory,
        switch (change.destination) {
          null => null,
          final name => _pathOf(name),
        },
      ),
    };
    if (event.type & _events != 0) _controller.add(event);
  }

  String _pathOf(String name) => name.isEmpty
      ? _path
      : _path.endsWith('/')
      ? '$_path$name'
      : '$_path/$name';

  @override
  void onEnd() => _controller.close();
}
