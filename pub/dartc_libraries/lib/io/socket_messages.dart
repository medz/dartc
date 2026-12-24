part of 'io.dart';

/// Something open of this program, on its way to another or from there.
///
/// Only one of the methods can be called, and only once. Nobody checks that it
/// is of that kind.
abstract interface class ResourceHandle {
  factory fromFile(RandomAccessFile file) => _Handle((file as _OpenFile)._free);
  factory fromSocket(Socket socket) => .fromRawSocket((socket as _Socket)._raw);
  factory fromRawSocket(RawSocket socket) =>
      _Handle((socket as _RawSocket)._file);
  factory fromRawDatagramSocket(RawDatagramSocket socket) =>
      _Handle((socket as _RawDatagramSocket)._file);
  factory fromStdin(Stdin stdin) => _Handle(stdin._file);
  factory fromStdout(Stdout stdout) => _Handle(stdout._file);
  factory fromReadPipe(ReadPipe pipe) =>
      _Handle((pipe as _ReadPipe)._input.file);
  factory fromWritePipe(WritePipe pipe) => _Handle((pipe as _WritePipe)._file);

  RandomAccessFile toFile();
  Socket toSocket();
  RawSocket toRawSocket();
  RawDatagramSocket toRawDatagramSocket();
  ReadPipe toReadPipe();
  WritePipe toWritePipe();
}

@pragma('vm:isolate-unsendable')
final class _Handle(final int _file) implements ResourceHandle {
  var _isTaken = false;

  int _take() {
    if (_isTaken) throw StateError('The handle was used before');
    _isTaken = true;
    return _file;
  }

  /// The other side may have set it to wait.
  int _takeWithoutWait() {
    final file = _take();
    setNonBlocking(file, isNonBlocking: true);
    return file;
  }

  @override
  RandomAccessFile toFile() => _OpenFile('', _take());

  @override
  Socket toSocket() => _Socket(toRawSocket());

  @override
  RawSocket toRawSocket() => _RawSocket(_takeWithoutWait());

  @override
  RawDatagramSocket toRawDatagramSocket() =>
      _RawDatagramSocket(_takeWithoutWait());

  @override
  ReadPipe toReadPipe() => _ReadPipe(_Input(_takeWithoutWait(), ''));

  @override
  WritePipe toWritePipe() => _WritePipe(_takeWithoutWait());
}

/// Something that comes with the bytes of a message.
abstract interface class SocketControlMessage {
  /// Gives the other side what [handles] stand for.
  factory fromHandles(List<ResourceHandle> handles) => _ControlMessage(
    ControlMessage.handles([
      for (final handle in handles) (handle as _Handle)._file,
    ]),
  );

  /// What the other side gave. Can only be called once.
  List<ResourceHandle> extractHandles();

  // What the system calls the kind of the message.
  int get level;
  int get type;
  Uint8List get data;
}

final class _ControlMessage(final ControlMessage _message)
    implements SocketControlMessage {
  @override
  List<ResourceHandle> extractHandles() {
    final rights = ControlMessage.handles(const []);
    final data = _message.data;
    return [
      if (level == rights.level && type == rights.type)
        for (var i = 0; i + 4 <= data.length; i += 4) _Handle(data.getInt32(i)),
    ];
  }

  @override
  int get level => _message.level;
  @override
  int get type => _message.type;
  @override
  Uint8List get data => _listOf(_message.data, _message.data.length);
}

/// Data that a socket got together with control messages.
final class SocketMessage(
  final Uint8List data,
  final List<SocketControlMessage> controlMessages,
);
