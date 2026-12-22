part of 'convert.dart';

/// Takes data in pieces.
abstract interface class ChunkedConversionSink<T>() implements Sink<T> {
  /// Calls [callback] with all pieces once the sink is closed.
  factory withCallback(void Function(List<T> accumulated) callback) =
      _PiecesSink<T>;

  @override
  void add(T chunk);

  @override
  void close();
}

final class _PiecesSink<T>(var void Function(List<T> accumulated)? _callback)
    implements ChunkedConversionSink<T> {
  final _pieces = <T>[];

  @override
  void add(T chunk) => _pieces.add(chunk);

  @override
  void close() {
    final callback = _callback;
    _callback = null;
    callback?.call(_pieces);
  }
}
