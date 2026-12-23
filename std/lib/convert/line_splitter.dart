// Copyright (c) 2013, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of "dart:convert";

// Character constants.



/// A [StreamTransformer] that splits a [String] into individual lines.
///
/// A line is terminated by either:
/// * a CR, carriage return: U+000D ('\r')
/// * a LF, line feed (Unix line break): U+000A ('\n') or
/// * a CR+LF sequence (DOS/Windows line break), and
/// * a final non-empty line can be ended by the end of the input.
///
/// The resulting lines do not contain the line terminators.
///
/// Example:
/// ```dart
/// const splitter = LineSplitter();
/// const sampleText =
///     'Dart is: \r an object-oriented \n class-based \n garbage-collected '
///     '\r\n language with C-style syntax \r\n';
///
/// final sampleTextLines = splitter.convert(sampleText);
/// for (var i = 0; i < sampleTextLines.length; i++) {
///   print('$i: ${sampleTextLines[i]}');
/// }
/// // 0: Dart is:
/// // 1:  an object-oriented
/// // 2:  class-based
/// // 3:  garbage-collected
/// // 4:  language with C-style syntax
/// ```
final class LineSplitter extends StreamTransformerBase<String, String> {
  const LineSplitter();

  /// Split [lines] into individual lines.
  ///
  /// If [start] and [end] are provided, only split the contents of
  /// `lines.substring(start, end)`. The [start] and [end] values must
  /// specify a valid sub-range of [lines]
  /// (`0 <= start <= end <= lines.length`).
  external static Iterable<String> split(String lines, [int start = 0, int? end]) ;




  external List<String> convert(String data) ;























  external StringConversionSink startChunkedConversion(Sink<String> sink) ;





  external Stream<String> bind(Stream<String> stream) ;


}

class _LineSplitterSink extends StringConversionSink {
  final StringConversionSink _sink;





























  _LineSplitterSink(this._sink);

  external void addSlice(String chunk, int start, int end, bool isLast) ;















  external void close() ;

































































































}

class _LineSplitterEventSink extends _LineSplitterSink
    implements EventSink<String> {


  _LineSplitterEventSink(EventSink<String> eventSink)

;

  external void addError(Object o, [StackTrace? stackTrace]) ;


}

class _LineSplitIterable extends Iterable<String> {
  final String _source;
  final int _start, _end;
  _LineSplitIterable(this._source, this._start, this._end);
  external Iterator<String> get iterator ;
}

class _LineSplitIterator implements Iterator<String> {
  final String _source;
  final int _end;
  int _start;



  _LineSplitIterator(this._source, this._start, this._end);

  external bool moveNext() ;



























  // Creates string lazily on first request.
  // Makes it cheaper to do `LineSplitter.split(input).skip(5)...`.
  external String get current ;


}
