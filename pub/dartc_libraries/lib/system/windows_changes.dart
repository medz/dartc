part of 'system.dart';

/// What Windows tells about changes in a directory, as constants of `WinNT.h`.
abstract final class DirectoryNotice() {
  static const int added = 1;
  static const int removed = 2;
  static const int modified = 3;
  static const int movedFrom = 4;
  static const int movedTo = 5;
}

@Native<
  Int32 Function(
    IntPtr,
    IntPtr,
    Uint32,
    Int32,
    Uint32,
    IntPtr,
    IntPtr,
    IntPtr,
    Uint32,
  )
>(symbol: 'ReadDirectoryChangesExW', isLeaf: true)
external int _askForChanges(
  int directory,
  int to,
  int size,
  int recursive,
  int filter,
  int done,
  int operation,
  int routine,
  int form,
);

/// A file that tells of what changes in the directory at [path], and in those
/// within if it [isRecursive], from now on.
int openDirectoryChanges(Bytes path, {required bool isRecursive}) {
  const listsNames = 1;
  const evenDirectories = 0x02000000;
  const overlapped = 0x40000000;
  final directory = _openHandle(
    _widePath(path),
    listsNames,
    _openExisting,
    evenDirectories | overlapped,
  );
  if (directory < 0) return directory;
  final file = _openRecord(
    isRecursive ? _treeKind : _directoryKind,
    directory,
    _newEvent(),
  );
  _beginWait(_recordOf(file));
  return _own(file);
}

/// Lets the system write the next changes to what [record] holds. It keeps
/// those that happen until then.
void _askRecord(int record) {
  // Names, attributes, sizes, times of the last change, and rights.
  const everything = 0x1 | 0x2 | 0x4 | 0x8 | 0x10 | 0x100;
  const withStatus = 2;
  final result = _called(
    _askForChanges(
      loadInt64(record + _recordObject),
      _heldBy(record),
      _heldBytes,
      loadInt64(record + _recordKind) == _treeKind ? 1 : 0,
      everything,
      0,
      record + _operation,
      0,
      withStatus,
    ),
  );
  store64(record + _recordBusy, 1);
  if (result >= 0) return;
  // The reader learns of it.
  store64(record + _recordBusy, result);
  _setEvent(loadInt64(record));
}

/// Moves the changes that the system told to [bytes].
int _takeChanges(int record, Bytes bytes, int at, int count) {
  final state = loadInt64(record + _recordBusy);
  if (state == 0 || !_isReady(record)) return -ErrorCode.again;
  store64(record + _recordBusy, 0);
  if (state < 0) return state;
  final size = _finishOperation(record);
  if (size > 0) {
    bytes.copy(at, .at(_heldBy(record), _heldBytes), 0, min(size, count));
  }
  return size;
}
