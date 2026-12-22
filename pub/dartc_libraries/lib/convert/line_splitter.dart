part of 'convert.dart';

/// Splits text into lines. A line ends with CR, LF, or CR and LF, and the last
/// one also with the text.
final class const LineSplitter() extends StreamTransformerBase<String, String> {
  static Iterable<String> split(String lines, [int start = 0, int? end]) =>
      _Lines(
        lines,
        start,
        RangeError.checkValidRange(start, end, lines.length),
      );

  List<String> convert(String data) => [...split(data)];

  StringConversionSink startChunkedConversion(Sink<String> sink) =>
      _LineSink(sink);

  @override
  Stream<String> bind(Stream<String> stream) =>
      Stream.eventTransformed(stream, _LineEvents.new);
}

/// The first CR or LF from [at] on, or [end].
int _lineEnd(String text, int at, int end) {
  if (isNarrow(text)) {
    for (; at + 8 <= end; at += 8) {
      final word = textWordAt(text, at);
      final marks = (_marks(word, 0x0a) | _marks(word, 0x0d)) & _tops;
      if (marks != 0) return at + (trailingZeros(marks) >>> 3);
    }
  }
  while (at < end && !_endsLine(_unitAt(text, at))) {
    at++;
  }
  return at;
}

bool _endsLine(int unit) => unit == 0x0a || unit == 0x0d;

/// What follows the line end at [at].
int _afterLineEnd(String text, int at, int end) =>
    _unitAt(text, at) == 0x0d && at + 1 < end && _unitAt(text, at + 1) == 0x0a
    ? at + 2
    : at + 1;

final class _Lines(final String _text, final int _start, final int _end)
    extends Iterable<String> {
  @override
  Iterator<String> get iterator => _LineIterator(_text, _start, _end);
}

final class _LineIterator(final String _text, int _start, final int _end)
    implements Iterator<String> {
  int _next = _start;
  String? _line;

  @override
  String get current => _line!;

  @override
  bool moveNext() {
    if (_next == _end) {
      _line = null;
      return false;
    }
    final last = _lineEnd(_text, _next, _end);
    _line = _text.substring(_next, last);
    _next = last == _end ? _end : _afterLineEnd(_text, last, _end);
    return true;
  }
}

/// Keeps the start of a line at the end of a piece for the next one.
final class _LineSink(final Sink<String> _sink) extends StringConversionSink {
  final _kept = StringBuffer();

  /// Whether the last piece ended with CR, so that an LF is a part of it.
  bool _skipsFeed = false;

  @override
  void addSlice(String chunk, int start, int end, bool isLast) {
    RangeError.checkValidRange(start, end, chunk.length);
    if (start < end) {
      if (_skipsFeed && _unitAt(chunk, start) == 0x0a) start++;
      _skipsFeed = _unitAt(chunk, end - 1) == 0x0d;
      _addLines(chunk, start, end);
    }
    if (isLast) close();
  }

  void _addLines(String chunk, int start, int end) {
    while (true) {
      final last = _lineEnd(chunk, start, end);
      final part = chunk.substring(start, last);
      if (last == end) {
        _kept.write(part);
        return;
      }
      if (_kept.isEmpty) {
        _sink.add(part);
      } else {
        _kept.write(part);
        _sink.add(_kept.toString());
        _kept.clear();
      }
      start = _afterLineEnd(chunk, last, end);
    }
  }

  @override
  void close() {
    if (_kept.isNotEmpty) _sink.add(_kept.toString());
    _kept.clear();
    _sink.close();
  }
}

final class _LineEvents(final EventSink<String> _events)
    implements EventSink<String> {
  late final _lines = _LineSink(_events);

  @override
  void add(String event) => _lines.add(event);

  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _events.addError(error, stackTrace);

  @override
  void close() => _lines.close();
}
