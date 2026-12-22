part of 'convert.dart';

/// Takes bytes in pieces, which can be a part of a list.
abstract mixin class const ByteConversionSink()
    implements ChunkedConversionSink<List<int>> {
  /// Calls [callback] with all bytes once the sink is closed.
  factory withCallback(void Function(List<int> accumulated) callback) =
      _BytesSink;

  factory from(Sink<List<int>> sink) = _ByteAdapterSink;

  /// Adds the bytes from [start] to [end], and closes the sink if [isLast].
  /// The caller can change [chunk] afterwards.
  void addSlice(List<int> chunk, int start, int end, bool isLast) {
    add(chunk.sublist(start, end));
    if (isLast) close();
  }
}

typedef ByteConversionSinkBase = ByteConversionSink;

final class _BytesSink(var void Function(List<int> accumulated)? _callback)
    extends ByteConversionSink {
  final _bytes = BytesBuilder();

  @override
  void add(List<int> chunk) => _bytes.add(chunk);

  @override
  void close() {
    final callback = _callback;
    _callback = null;
    callback?.call(_bytes.takeBytes());
  }
}

final class _ByteAdapterSink(final Sink<List<int>> _sink)
    extends ByteConversionSink {
  @override
  void add(List<int> chunk) => _sink.add(chunk);

  @override
  void close() => _sink.close();
}

/// Converts each piece on its own.
final class _EachBytesSink<T>(
  final Sink<T> _sink,
  final T Function(List<int> chunk, int start, int end) _convert,
) extends ByteConversionSink {
  @override
  void add(List<int> chunk) => addSlice(chunk, 0, chunk.length, false);

  @override
  void addSlice(List<int> chunk, int start, int end, bool isLast) {
    _sink.add(_convert(chunk, start, end));
    if (isLast) close();
  }

  @override
  void close() => _sink.close();
}
