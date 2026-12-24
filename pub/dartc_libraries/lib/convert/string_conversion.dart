part of 'convert.dart';

/// Takes text in pieces, which can be a part of a String.
abstract mixin class const StringConversionSink()
    implements ChunkedConversionSink<String> {
  /// Calls [callback] with the whole text once the sink is closed.
  factory withCallback(void Function(String accumulated) callback) = _TextSink;

  factory from(Sink<String> sink) = _StringAdapterSink;

  factory fromStringSink(StringSink sink) = _WritingSink;

  /// Adds the text from [start] to [end], and closes the sink if [isLast].
  void addSlice(String chunk, int start, int end, bool isLast);

  @override
  void add(String str) => addSlice(str, 0, str.length, false);

  /// This sink for UTF-8. Only the result can be used after the call.
  ByteConversionSink asUtf8Sink(bool allowMalformed) =>
      Utf8Decoder(allowMalformed: allowMalformed).startChunkedConversion(this);

  /// This sink for what a StringSink takes. Only the result can be used after
  /// the call.
  ClosableStringSink asStringSink() => _PieceStringSink(this);
}

/// A [StringSink] with an end.
abstract interface class ClosableStringSink implements StringSink {
  /// Writes to [sink] and calls [onClose] at the end.
  factory fromStringSink(StringSink sink, void Function() onClose) =
      _ClosableStringSink;

  void close();
}

typedef StringConversionSinkBase = StringConversionSink;
typedef StringConversionSinkMixin = StringConversionSink;

base class _WritingSink(final StringSink _sink) extends StringConversionSink {
  final _piece = Utf8Piece();

  /// Whether [_addPiece] can write. A class that extends StringBuffer may
  /// expect text.
  bool get _takesPieces => _sink.runtimeType == StringBuffer;

  /// Gives where the text ends, as [writeWideUtf8] does.
  int _addPiece(Bytes bytes, int start, int end, bool allowMalformed) {
    final piece = _piece
      ..bytes = bytes
      ..start = start
      ..end = end
      ..allowMalformed = allowMalformed;
    _sink.write(piece);
    return piece.end;
  }

  void _addReplacement() => _sink.writeCharCode(0xfffd);

  @override
  void addSlice(String chunk, int start, int end, bool isLast) {
    _sink.write(chunk.substring(start, end));
    if (isLast) close();
  }

  @override
  void close() {}

  @override
  ClosableStringSink asStringSink() => _ClosableStringSink(_sink, close);
}

final class _TextSink(var void Function(String accumulated)? _callback)
    extends _WritingSink {
  this : super(StringBuffer());

  @override
  void close() {
    final callback = _callback;
    _callback = null;
    callback?.call(_sink.toString());
  }
}

final class _StringAdapterSink(final Sink<String> _sink)
    extends StringConversionSink {
  @override
  void addSlice(String chunk, int start, int end, bool isLast) {
    _sink.add(chunk.substring(start, end));
    if (isLast) close();
  }

  @override
  void close() => _sink.close();
}

/// Converts each piece on its own.
final class _EachTextSink<T>(
  final Sink<T> _sink,
  final T Function(String chunk, int start, int end) _convert,
) extends StringConversionSink {
  @override
  void addSlice(String chunk, int start, int end, bool isLast) {
    _sink.add(_convert(chunk, start, end));
    if (isLast) close();
  }

  @override
  void close() => _sink.close();
}

final class _ClosableStringSink(
  final StringSink _sink,
  final void Function() _onClose,
) implements ClosableStringSink {
  @override
  void write(Object? object) => _sink.write(object);

  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) =>
      _sink.writeAll(objects, separator);

  @override
  void writeln([Object? object = '']) => _sink.writeln(object);

  @override
  void writeCharCode(int charCode) => _sink.writeCharCode(charCode);

  @override
  void close() => _onClose();
}

final class _PieceStringSink(final StringConversionSink _sink)
    implements ClosableStringSink {
  @override
  void write(Object? object) => _sink.add(object.toString());

  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) =>
      write(objects.join(separator));

  @override
  void writeln([Object? object = '']) => write('$object\n');

  @override
  void writeCharCode(int charCode) => write(String.fromCharCode(charCode));

  @override
  void close() => _sink.close();
}
