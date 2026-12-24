// Copyright (c) 2013, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of "dart:_http";

// Global constants.
class _Const {
  // Bytes for "HTTP".
  static const HTTP = [72, 84, 84, 80];
  // Bytes for "HTTP/1.".
  static const HTTP1DOT = [72, 84, 84, 80, 47, 49, 46];
  // Bytes for "HTTP/1.0".
  static const HTTP10 = [72, 84, 84, 80, 47, 49, 46, 48];
  // Bytes for "HTTP/1.1".
  static const HTTP11 = [72, 84, 84, 80, 47, 49, 46, 49];

  static const bool T = true;
  static const bool F = false;
  // Loopup-map for the following characters: '()<>@,;:\\"/[]?={} \t'.
  static const SEPARATOR_MAP = [
    F, F, F, F, F, F, F, F, F, T, F, F, F, F, F, F, F, F, F, F, F, F, F, F, //
    F, F, F, F, F, F, F, F, T, F, T, F, F, F, F, F, T, T, F, F, T, F, F, T, //
    F, F, F, F, F, F, F, F, F, F, T, T, T, T, T, T, T, F, F, F, F, F, F, F, //
    F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, T, T, T, F, F, //
    F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, //
    F, F, F, T, F, T, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, //
    F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, //
    F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, //
    F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, //
    F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, //
    F, F, F, F, F, F, F, F, F, F, F, F, F, F, F, F,
  ];
}

// Frequently used character codes.
// TODO(lrn): Make lower case, move into separate library, import with prefix.
class _CharCode {
  static const int NONE = -1;
  static const int HT = 0x09;
  static const int LF = 0x0A;
  static const int CR = 0x0D;
  static const int SP = 0x20;
  static const int QUOTE = 0x22;
  static const int COMMA = 0x2C;
  static const int MINUS = 0x2D;
  static const int SLASH = 0x2F;
  static const int ZERO = 0x30;
  static const int ONE = 0x31;
  static const int NINE = 0x39;
  static const int COLON = 0x3A;
  static const int SEMI_COLON = 0x3B;
  static const int EQUALS = 0x3D;
  static const int LETTER_A = 0x41;
  static const int LETTER_Z = 0x5A;
  static const int BACKSLASH = 0x5C;
  static const int LETTER_a = 0x61;
  static const int LETTER_z = 0x7A;
  static const int DEL = 0x7F;
  // For month name abbreviations.
  static const int a = 0x61; // apr
  static const int b = 0x62; // feb
  static const int c = 0x63; // oct
  static const int d = 0x64; // dec
  static const int e = 0x65; // dec
  static const int f = 0x66; // feb
  static const int g = 0x67; // aug
  static const int j = 0x6A; // jan
  static const int l = 0x6C; // jul
  static const int m = 0x6D; // mar
  static const int n = 0x6E; // jan
  static const int o = 0x6F; // nov
  static const int p = 0x70; // sep
  static const int r = 0x72; // apr
  static const int s = 0x73; // sep
  static const int t = 0x74; // oct
  static const int u = 0x75; // aug
  static const int v = 0x76; // nov
  static const int y = 0x79; // apr
}

// States of the HTTP parser state machine.
class _State {
  static const int START = 0;
  static const int METHOD_OR_RESPONSE_HTTP_VERSION = 1;
  static const int RESPONSE_HTTP_VERSION = 2;
  static const int REQUEST_LINE_METHOD = 3;
  static const int REQUEST_LINE_URI = 4;
  static const int REQUEST_LINE_HTTP_VERSION = 5;
  static const int REQUEST_LINE_ENDING = 6;
  static const int RESPONSE_LINE_STATUS_CODE = 7;
  static const int RESPONSE_LINE_REASON_PHRASE = 8;
  static const int RESPONSE_LINE_ENDING = 9;
  static const int HEADER_START = 10;
  static const int HEADER_FIELD = 11;
  static const int HEADER_VALUE_START = 12;
  static const int HEADER_VALUE = 13;
  static const int HEADER_VALUE_FOLD_OR_END_CR = 14;
  static const int HEADER_VALUE_FOLD_OR_END = 15;
  static const int HEADER_ENDING = 16;

  static const int CHUNK_SIZE_STARTING_CR = 17;
  static const int CHUNK_SIZE_STARTING = 18;
  static const int CHUNK_SIZE = 19;
  static const int CHUNK_SIZE_EXTENSION = 20;
  static const int CHUNK_SIZE_ENDING = 21;
  static const int CHUNKED_BODY_DONE_CR = 22;
  static const int CHUNKED_BODY_DONE = 23;
  static const int BODY = 24;
  static const int CLOSED = 25;
  static const int UPGRADED = 26;
  static const int FAILURE = 27;

  static const int FIRST_BODY_STATE = CHUNK_SIZE_STARTING_CR;
}

// HTTP version of the request or response being parsed.
class _HttpVersion {
  static const int UNDETERMINED = 0;
  static const int HTTP10 = 1;
  static const int HTTP11 = 2;
}

// States of the HTTP parser state machine.
class _MessageType {
  static const int UNDETERMINED = 0;
  static const int REQUEST = 1;
  static const int RESPONSE = 0;
}

/// The _HttpDetachedStreamSubscription takes a subscription and some extra data,
/// and makes it possible to "inject" the data in from of other data events
/// from the subscription.
///
/// It does so by overriding pause/resume, so that once the
/// _HttpDetachedStreamSubscription is resumed, it'll deliver the data before
/// resuming the underlying subscription.
class _HttpDetachedStreamSubscription implements StreamSubscription<Uint8List> {
  final StreamSubscription<Uint8List> _subscription;
  Uint8List? _injectData;
  void Function(Uint8List data)? _userOnData;




  _HttpDetachedStreamSubscription(
    this._subscription,
    this._injectData,
    this._userOnData,
  );

  external bool get isPaused ;

  external Future<T> asFuture<T>([T? futureValue]) ;


  external Future cancel() ;





  external void onData(void Function(Uint8List data)? handleData) ;




  external void onDone(void Function()? handleDone) ;



  external void onError(Function? handleError) ;



  external void pause([Future? resumeSignal]) ;










  external void resume() ;























}

class _HttpDetachedIncoming extends Stream<Uint8List> {
  final StreamSubscription<Uint8List>? _subscription;
  final Uint8List? _bufferedData;

  _HttpDetachedIncoming(this._subscription, this._bufferedData);

  external StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) ;
























}

/// HTTP parser which parses the data stream given to [consume].
///
/// If an HTTP parser error occurs, the parser will signal an error to either
/// the current _HttpIncoming or the _parser itself.
///
/// The connection upgrades (e.g. switching from HTTP/1.1 to the
/// WebSocket protocol) is handled in a special way. If connection
/// upgrade is specified in the headers, then on the callback to
/// [:responseStart:] the [:upgrade:] property on the [:HttpParser:]
/// object will be [:true:] indicating that from now on the protocol is
/// not HTTP anymore and no more callbacks will happen, that is
/// [:dataReceived:] and [:dataEnd:] are not called in this case as
/// there is no more HTTP data. After the upgrade the method
/// [:readUnparsedData:] can be used to read any remaining bytes in the
/// HTTP parser which are part of the protocol the connection is
/// upgrading to. These bytes cannot be processed by the HTTP parser
/// and should be handled according to whatever protocol is being
/// upgraded to.
class _HttpParser extends Stream<_HttpIncoming> {
  // State.


  // The data that is currently being parsed.



  // Whether a HTTP request is being parsed (as opposed to a response).
  final bool _requestParser;






















  bool connectMethod ;



  // The limit for parsing chunk size


  // The current incoming connection.







  factory _HttpParser.requestParser() ;



  factory _HttpParser.responseParser() ;



  _HttpParser._(this._requestParser)
     ;


















  external StreamSubscription<_HttpIncoming> listen(
    void Function(_HttpIncoming event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) ;








  external void listenToStream(Stream<Uint8List> stream) ;


























  // Process end of headers. Returns true if the parser should stop
  // parsing and return. This will be in case of either an upgrade
  // request or a request or response with an empty body.





















































































  // From RFC 2616.
  // generic-message = start-line
  //                   *(message-header CRLF)
  //                   CRLF
  //                   [ message-body ]
  // start-line      = Request-Line | Status-Line
  // Request-Line    = Method SP Request-URI SP HTTP-Version CRLF
  // Status-Line     = HTTP-Version SP Status-Code SP Reason-Phrase CRLF
  // message-header  = field-name ":" [ field-value ]
  //
  // Per section 19.3 "Tolerant Applications" CRLF treats LF as a terminator
  // and leading CR is ignored. Use of standalone CR is not allowed.






























































































































































































































































































































































































































































































































































  external String? get version ;









  external int get messageType ;
  external int get transferLength ;
  external bool get upgrade ;
  external bool get persistentConnection ;

  external void set isHead(bool value) ;



  external _HttpDetachedIncoming detachIncoming() ;





  external Uint8List? readUnparsedData() ;


































































































  // expected should already be lowercase.



































































































































































}

/// Growable byte accumulator backed by a [Uint8List].
// TODO(64470): Use BytesBuilder once it is efficient.
class _Bytes {

  int length ;

  external bool get isEmpty ;

  external int operator [](int i) ;

  @pragma('vm:prefer-inline')
  external void add(int byte) ;












  external void clear() ;

  external String bytesToString() ;
}
