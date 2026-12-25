part of 'io.dart';

/// An open file with a position, at which it is read and written. Only one
/// operation can be under way at a time.
abstract interface class RandomAccessFile() {
  Future<void> close();
  void closeSync();

  /// The next byte, or -1 at the end.
  Future<int> readByte();
  int readByteSync();

  /// Up to [count] bytes. None only at the end.
  Future<Uint8List> read(int count);
  Uint8List readSync(int count);

  /// Reads to [buffer] from [start] to [end] and gives the number of bytes.
  Future<int> readInto(List<int> buffer, [int start = 0, int? end]);
  int readIntoSync(List<int> buffer, [int start = 0, int? end]);

  Future<RandomAccessFile> writeByte(int value);

  /// Gives 1, the number of bytes.
  int writeByteSync(int value);

  /// Writes [buffer] from [start] to [end]. It must stay as it is until then.
  Future<RandomAccessFile> writeFrom(
    List<int> buffer, [
    int start = 0,
    int? end,
  ]);
  void writeFromSync(List<int> buffer, [int start = 0, int? end]);
  Future<RandomAccessFile> writeString(
    String string, {
    Encoding encoding = utf8,
  });
  void writeStringSync(String string, {Encoding encoding = utf8});

  Future<int> position();
  int positionSync();
  Future<RandomAccessFile> setPosition(int position);
  void setPositionSync(int position);

  /// Cuts or extends the file to [length] bytes.
  Future<RandomAccessFile> truncate(int length);
  void truncateSync(int length);
  Future<int> length();
  int lengthSync();

  /// Waits until the device has what was written, with the whole program.
  Future<RandomAccessFile> flush();
  void flushSync();

  /// Locks the bytes from [start] to [end], or all after [start] if [end] is
  /// -1. The lock holds for other processes, not for this one.
  Future<RandomAccessFile> lock([
    FileLock mode = FileLock.exclusive,
    int start = 0,
    int end = -1,
  ]);
  void lockSync([
    FileLock mode = FileLock.exclusive,
    int start = 0,
    int end = -1,
  ]);
  Future<RandomAccessFile> unlock([int start = 0, int end = -1]);
  void unlockSync([int start = 0, int end = -1]);

  @override
  String toString();

  String get path;
}

@pragma('vm:isolate-unsendable')
base class _OpenFile(@override final String path, final int _file)
    implements RandomAccessFile {
  late final _canWait = _canWaitFor(_file);
  var _isPending = false;
  var _isClosed = false;

  /// What keeps an operation from starting, if anything does.
  FileSystemException? get _obstacle => _isPending
      ? FileSystemException('An async operation is currently pending', path)
      : _isClosed
      ? FileSystemException('File closed', path)
      : null;

  /// The descriptor, unless another operation is under way.
  int get _free => switch (_obstacle) {
    null => _file,
    final obstacle => throw obstacle,
  };

  /// Keeps others out until [operation] is done.
  Future<T> _alone<T>(T Function() operation) async {
    _free;
    _isPending = true;
    try {
      return await _later(() {
        _isPending = false;
        return operation();
      });
    } finally {
      _isPending = false;
    }
  }

  /// The same for [steps], whose end lets others use the file.
  Future<T> _start<T>(_Steps<T> steps) {
    if (_obstacle case final obstacle?) return .error(obstacle);
    _isPending = true;
    return steps.start();
  }

  Future<RandomAccessFile> _did(void Function() operation) => _alone(() {
    operation();
    return this;
  });

  @override
  Future<void> close() => _alone(closeSync);

  @override
  void closeSync() {
    final file = _free;
    _isClosed = true;
    _checked(closeFile(file), 'Cannot close file', path);
  }

  @override
  Future<int> readByte() async => (await read(1)).firstOrNull ?? -1;

  @override
  int readByteSync() => readSync(1).firstOrNull ?? -1;

  @override
  Future<Uint8List> read(int count) {
    RangeError.checkNotNegative(count, 'count');
    return _start(_PartReading(this, count));
  }

  @override
  Uint8List readSync(int count) {
    RangeError.checkNotNegative(count, 'count');
    return _read(count);
  }

  /// Returns when a read to [bytes] finds something. The system waits for that
  /// itself.
  void _awaitBytes(Bytes bytes) {}

  /// Reads as much of [count] as one call gives.
  Uint8List _read(int count) {
    final file = _free, bytes = Bytes.unset(count);
    int length;
    do {
      if (count > 0) _awaitBytes(bytes);
      length = readFile(file, bytes, 0, count);
      // Another reader may have been faster.
    } while (length == -ErrorCode.again && _canWait);
    _checked(length, 'Cannot read file', path);
    bytes.fill(length, count, 0);
    return listOf(bytes, length) as Uint8List;
  }

  @override
  Future<int> readInto(List<int> buffer, [int start = 0, int? end]) async {
    final last = RangeError.checkValidRange(start, end, buffer.length);
    return _give(await read(last - start), buffer, start);
  }

  @override
  int readIntoSync(List<int> buffer, [int start = 0, int? end]) {
    final last = RangeError.checkValidRange(start, end, buffer.length);
    return _give(_read(last - start), buffer, start);
  }

  /// Puts [bytes] at [start] in [buffer] and gives their number.
  static int _give(Uint8List bytes, List<int> buffer, int start) {
    final length = bytes.length;
    if (length > 0) buffer.setRange(start, start + length, bytes);
    return length;
  }

  @override
  Future<RandomAccessFile> writeByte(int value) => writeFrom([value]);

  @override
  int writeByteSync(int value) {
    writeFromSync([value]);
    return 1;
  }

  @override
  Future<RandomAccessFile> writeFrom(
    List<int> buffer, [
    int start = 0,
    int? end,
  ]) {
    final last = RangeError.checkValidRange(start, end, buffer.length);
    return _start(_PartWriting(this, _bytesFrom(buffer, start, last)));
  }

  @override
  void writeFromSync(List<int> buffer, [int start = 0, int? end]) {
    final last = RangeError.checkValidRange(start, end, buffer.length);
    final memory = bytesOf(_bytesFrom(buffer, start, last));
    _checked(
      writeWholeFile(_free, memory, 0, last - start),
      'Cannot write file',
      path,
    );
  }

  @override
  Future<RandomAccessFile> writeString(
    String string, {
    Encoding encoding = utf8,
  }) async => writeFrom(encoding.encode(string));

  @override
  void writeStringSync(String string, {Encoding encoding = utf8}) =>
      writeFromSync(encoding.encode(string));

  @override
  Future<int> position() => _alone(positionSync);

  @override
  int positionSync() =>
      _checked(seekFile(_free, 0, .current), 'Cannot get position', path);

  @override
  Future<RandomAccessFile> setPosition(int position) =>
      _did(() => setPositionSync(position));

  @override
  void setPositionSync(int position) =>
      _checked(seekFile(_free, position, .start), 'Cannot set position', path);

  @override
  Future<RandomAccessFile> truncate(int length) =>
      _did(() => truncateSync(length));

  @override
  void truncateSync(int length) =>
      _checked(truncateFile(_free, length), 'Cannot truncate file', path);

  @override
  Future<int> length() => _alone(lengthSync);

  @override
  int lengthSync() => FileStatus.ofFile(_free)!.size;

  @override
  Future<RandomAccessFile> flush() => _start(_Flushing(this));

  @override
  void flushSync() =>
      _checked(synchronizeFile(_free), 'Cannot flush file', path);

  /// The length of a range, of which 0 means all that follows.
  static int _lockLength(int start, int end) {
    RangeError.checkNotNegative(start, 'start');
    if (end == -1) return 0;
    if (end <= start) throw RangeError.range(end, start + 1, null, 'end');
    return end - start;
  }

  int _tryLock(FileLock mode, int start, int end, {required bool waits}) =>
      lockFile(_free, mode._kind, start, _lockLength(start, end), waits: waits);

  @override
  Future<RandomAccessFile> lock([
    FileLock mode = FileLock.exclusive,
    int start = 0,
    int end = -1,
  ]) {
    _lockLength(start, end);
    if (!mode._waits) return _did(() => lockSync(mode, start, end));
    return _waitForLock(mode, start, end);
  }

  /// The program goes on while another holds the lock.
  Future<RandomAccessFile> _waitForLock(
    FileLock mode,
    int start,
    int end,
  ) async {
    while (true) {
      final result = await _alone(
        () => _tryLock(mode, start, end, waits: false),
      );
      if (result != -ErrorCode.again && result != -ErrorCode.noAccess) {
        _checked(result, 'lock failed', path);
        return this;
      }
      _isPending = true;
      await Future<void>.delayed(const Duration(milliseconds: 10));
      _isPending = false;
    }
  }

  @override
  void lockSync([
    FileLock mode = FileLock.exclusive,
    int start = 0,
    int end = -1,
  ]) => _checked(
    _tryLock(mode, start, end, waits: mode._waits),
    'lock failed',
    path,
  );

  @override
  Future<RandomAccessFile> unlock([int start = 0, int end = -1]) {
    _lockLength(start, end);
    return _did(() => unlockSync(start, end));
  }

  @override
  void unlockSync([int start = 0, int end = -1]) => _checked(
    lockFile(_free, .none, start, _lockLength(start, end), waits: false),
    'unlock failed',
    path,
  );

  @override
  String toString() => "RandomAccessFile: '$path'";
}

/// One that was opened without a wait, so that the system does not wait for the
/// first writer of a pipe either.
final class _NonBlockingFile(super.path, super._file) extends _OpenFile {
  @override
  void _awaitBytes(Bytes bytes) {
    // A signal ends the wait too.
    while (_canWait && _Steps._mustWait(_file, bytes)) {
      waitForFile(_file, forWriting: false);
    }
  }
}
