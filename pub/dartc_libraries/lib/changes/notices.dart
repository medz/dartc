part of 'changes.dart';

/// The notices of Linux about one file or directory.
final class _Notifier(
  final ChangeListener _listener,
  final Bytes _path,
  super.file, {
  required final bool isDirectory,
}) extends Watcher {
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

  @override
  void onReadable() {
    final bytes = Bytes(8192);
    // What moved, until the notice about its new name.
    (int, String, bool)? moved;
    while (!_isStopped) {
      final length = readFile(file, bytes, 0, bytes.length);
      if (length <= 0) break;
      // A `struct inotify_event`: the watch, the notice, what joins both sides
      // of a move, the size of the name and the name with zeros after it.
      for (var at = 0; at < length && !_isStopped;) {
        final notice = bytes.getUint32(at + 4);
        final cookie = bytes.getUint32(at + 8);
        final next = at + 16 + bytes.getUint32(at + 12);
        final name = _nameAt(bytes, at + 16, next);
        at = next;
        final isDirectory = notice & Notice.isDirectory != 0;
        if (moved case (final from, final old, final wasDirectory)) {
          moved = null;
          if (notice & Notice.movedTo != 0 && from == cookie) {
            _tell(.move, old, wasDirectory, name);
            continue;
          }
          _tell(.move, old, wasDirectory);
        }
        if (notice & Notice.movedFrom != 0) {
          moved = (cookie, name, isDirectory);
        } else {
          _take(notice, name, isDirectory);
        }
      }
    }
    if (moved case (_, final old, final wasDirectory)) {
      _tell(.move, old, wasDirectory);
    }
  }

  static String _nameAt(Bytes bytes, int start, int end) {
    var last = start;
    while (last < end && bytes.getUint8(last) != 0) {
      last++;
    }
    return textOf(bytes, start, last);
  }

  void _take(int notice, String name, bool isDirectory) {
    if (name.isEmpty) return _takeOwn(notice);
    final ChangeKind? kind = switch (notice & ~Notice.isDirectory) {
      Notice.created || Notice.movedTo => .create,
      Notice.deleted => .delete,
      Notice.modified => .content,
      Notice.attributes => .attributes,
      // More happened than the kernel keeps.
      _ => null,
    };
    if (kind != null) _tell(kind, name, isDirectory);
  }

  void _takeOwn(int notice) {
    if (notice & Notice.movedSelf != 0) {
      _endWith(.move);
    } else if (notice & Notice.deletedSelf != 0) {
      _endWith(.delete);
    } else if (notice & Notice.attributes != 0) {
      // A file that others still have open only loses its name.
      FileStatus.ofPath(_path, followsLinks: true) == null
          ? _endWith(.delete)
          : _tell(.attributes, '', isDirectory);
    } else if (notice & Notice.modified != 0) {
      _tell(.content, '', isDirectory);
    }
  }

  void _endWith(ChangeKind kind) {
    _tell(kind, '', isDirectory);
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
    if (_isStopped) return;
    _listener.onChange(
      Change(kind, name, isDirectory: isDirectory, destination: destination),
    );
    runTasks();
  }

  @override
  void onWritable() {}
}
