// Copyright (c) 2013, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of "dart:io";

/// The current system encoding.
///
/// This is used for converting from bytes to and from Strings when
/// communicating on stdin, stdout and stderr.
///
/// On Windows this will use the currently active code page for the conversion.
/// On all other systems it will always use UTF-8.
const SystemEncoding systemEncoding = const SystemEncoding();

/// The system encoding is the current code page on Windows and UTF-8 on Linux
/// and Mac.
final class SystemEncoding extends Encoding {
  /// Creates a const SystemEncoding.
  ///
  /// Users should use the top-level constant, [systemEncoding].
  const SystemEncoding();

  external String get name ;

  external List<int> encode(String input) ;
  external String decode(List<int> encoded) ;

  external Converter<String, List<int>> get encoder ;







  external Converter<List<int>, String> get decoder ;






}

class _WindowsCodePageEncoder extends Converter<String, List<int>> {
  const _WindowsCodePageEncoder();

  external List<int> convert(String input) ;







  /// Starts a chunked conversion.
  external StringConversionSink startChunkedConversion(Sink<List<int>> sink) ;




}

class _WindowsCodePageEncoderSink extends StringConversionSink {
  // TODO(floitsch): provide more efficient conversions when the input is
  // not a String.

  final Sink<List<int>> _sink;

  _WindowsCodePageEncoderSink(this._sink);

  external void close() ;



  external void add(String string) ;







  external void addSlice(String source, int start, int end, bool isLast) ;






}

class _WindowsCodePageDecoder extends Converter<List<int>, String> {
  const _WindowsCodePageDecoder();

  external String convert(List<int> input) ;



  /// Starts a chunked conversion.
  external ByteConversionSink startChunkedConversion(Sink<String> sink) ;




}

class _WindowsCodePageDecoderSink extends ByteConversionSink {
  // TODO(floitsch): provide more efficient conversions when the input is
  // a slice.

  final Sink<String> _sink;

  _WindowsCodePageDecoderSink(this._sink);

  external void close() ;



  external void add(List<int> bytes) ;


}
