part of 'changes.dart';

/// The notices of Windows about one directory or a tree of them.
final class _DirectoryNotifier(
  final ChangeListener _listener,
  final Bytes _path,
  super.file,
) extends Watcher {
  this {
    watch(forReading: true, forWriting: false);
  }

  var _isStopped = false;

  void stop() {
    if (_isStopped) return;
    _isStopped = true;
    unwatch();
    closeFile(file);
  }

  /// When the content of each file last changed, as far as the listener knows,
  /// in the time of Windows.
  final _contents = <String, int>{};
  final int _began = DateTime.now().microsecondsSinceEpoch * 10 + _epoch;
  static const _epoch = 116444736000000000;

  /// What moved, until the notice about its new name.
  (String, bool)? _moved;

  @override
  void onReadable() {
    final bytes = Bytes(65536);
    final length = readFile(file, bytes, 0, bytes.length);
    if (length == -ErrorCode.again) return;
    // More happened than the system keeps, or the directory is gone.
    if (length <= 0) return _end();
    // A `FILE_NOTIFY_EXTENDED_INFORMATION`, of which these are used: the place
    // of the next one, the notice, the times of the last changes of the content
    // and of anything, the attributes, and the name with its size.
    for (var at = 0; !_isStopped;) {
      final next = bytes.getUint32(at);
      final name = String.fromCharCodes([
        for (var i = 0; i < bytes.getUint32(at + 80); i += 2)
          bytes.getUint16(at + 84 + i),
      ]);
      const directory = 0x10;
      _take(
        bytes.getUint32(at + 4),
        name,
        bytes.getInt64(at + 16),
        isDirectory: bytes.getUint32(at + 56) & directory != 0,
      );
      if (next == 0) break;
      at += next;
    }
  }

  void _take(int notice, String name, int time, {required bool isDirectory}) {
    if (_moved case (final old, final wasDirectory)) {
      _moved = null;
      if (notice == DirectoryNotice.movedTo) {
        return _tell(.move, old, wasDirectory, name);
      }
      _tell(.move, old, wasDirectory);
    }
    switch (notice) {
      case DirectoryNotice.movedFrom:
        _moved = (name, isDirectory);
      case DirectoryNotice.added || DirectoryNotice.movedTo:
        _tell(.create, name, isDirectory);
      case DirectoryNotice.removed:
        _contents.remove(name);
        _tell(.delete, name, isDirectory);
      case DirectoryNotice.modified:
        final isNew = time > (_contents[name] ?? _began);
        if (isNew) _contents[name] = time;
        _tell(isNew ? .content : .attributes, name, isDirectory);
    }
  }

  void _end() {
    final isGone = FileStatus.ofPath(_path, followsLinks: true) == null;
    if (isGone) _tell(.delete, '', true);
    if (_isStopped) return;
    stop();
    _listener.onEnd();
    runTasks();
  }

  void _tell(
    ChangeKind kind,
    String name,
    bool isDirectory, [
    String? destination,
  ]) {
    // The listener may have stopped at an earlier change.
    if (_isStopped) return;
    _listener.onChange(
      Change(kind, name, isDirectory: isDirectory, destination: destination),
    );
    runTasks();
  }

  @override
  void onWritable() {}
}
