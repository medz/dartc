part of 'convert.dart';

/// Converts an object to JSON.
final class const JsonEncoder._(
  /// What begins a line once for each level. All is one line without it.
  final String? indent,
  final Object? Function(dynamic object)? _toEncodable,
) extends Converter<Object?, String> {
  const new([Object? Function(dynamic object)? toEncodable])
    : this._(null, toEncodable);

  const new withIndent(
    String? indent, [
    Object? Function(dynamic object)? toEncodable,
  ]) : this._(indent, toEncodable);

  @override
  String convert(Object? object) =>
      (_JsonTextWriter(indent, _toEncodable)..write(object)).text;

  /// The sink takes one object.
  @override
  ChunkedConversionSink<Object?> startChunkedConversion(Sink<String> sink) =>
      _OneObjectSink((object) => sink.add(convert(object)), sink.close);

  @override
  Converter<Object?, T> fuse<T>(Converter<String, T> other) =>
      other is Utf8Encoder
      ? JsonUtf8Encoder(indent, _toEncodable) as Converter<Object?, T>
      : super.fuse(other);
}

/// Converts an object to JSON in UTF-8 without a String in between.
final class JsonUtf8Encoder([
  final String? _indent,
  final dynamic Function(dynamic object)? _toEncodable,
  int? bufferSize,
]) extends Converter<Object?, List<int>> {
  final int _pieceSize;

  this
    : _pieceSize = RangeError.checkValueInInterval(
        bufferSize ?? 1024,
        1,
        1 << 32,
        'bufferSize',
      );

  @override
  List<int> convert(Object? object) {
    final bytes = BytesBuilder(copy: false);
    _write(object, bytes.add);
    return bytes.takeBytes();
  }

  void _write(Object? object, void Function(List<int> piece) add) =>
      _JsonUtf8Writer(_indent, _toEncodable, Uint8List(_pieceSize), add)
        ..write(object)
        ..flush();

  @override
  ChunkedConversionSink<Object?> startChunkedConversion(Sink<List<int>> sink) =>
      _OneObjectSink((object) => _write(object, sink.add), sink.close);
}

final class _OneObjectSink(
  final void Function(Object? object) _convert,
  final void Function() _close,
) implements ChunkedConversionSink<Object?> {
  bool _isDone = false;

  @override
  void add(Object? chunk) {
    if (_isDone) throw StateError('Only one object can be converted');
    _isDone = true;
    _convert(chunk);
    _close();
  }

  /// Without an object there is nothing to end, and after one it is done.
  @override
  void close() {}
}
