part of 'io.dart';

/// Takes bytes at one end and gives them at the other.
abstract interface class Pipe {
  static Future<Pipe> create() => _later(Pipe.createSync);

  factory createSync() {
    final (from, to) = makePipe();
    _checked(from, 'Cannot create pipe', '');
    setNonBlocking(from, isNonBlocking: true);
    setNonBlocking(to, isNonBlocking: true);
    return _Pipe(_ReadPipe(_Input(from, '')), _WritePipe(to));
  }

  ReadPipe get read;
  WritePipe get write;
}

/// The end of a [Pipe] that gives the bytes until the other one is closed.
abstract interface class ReadPipe() implements Stream<List<int>>;

/// The end of a [Pipe] that takes bytes.
abstract interface class WritePipe() implements IOSink;

final class _Pipe(
  @override final ReadPipe read,
  @override final WritePipe write,
) implements Pipe;

@pragma('vm:isolate-unsendable')
final class _ReadPipe(final _Input _input)
    extends Stream<List<int>>
    implements ReadPipe {
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _input.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
}

@pragma('vm:isolate-unsendable')
final class _WritePipe(final int _file) extends _IOSink implements WritePipe {
  this : super(_Output(() => Future.value(_file), ''), utf8);
}
