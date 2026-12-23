// Copyright (c) 2013, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of "dart:_http";







// 0x7fffffffffffffff defined in a JS-friendly way to work around a warning
// issued when compiling this code. Note that this code is never actually
// used on the Web, so it is safe to simply work around the warning.
const int _kMaxInt = (0x1fffffffffffff << 10) + 23;

const int _kDefaultWebSocketMaxPayloadLength = int.fromEnvironment(
  "dart.io.default.ws.max.payload.length",
  defaultValue: _kMaxInt,
);

// Matches _WebSocketOpcode.
class _WebSocketMessageType {
  static const int NONE = 0;
  static const int TEXT = 1;
  static const int BINARY = 2;
}

class _WebSocketOpcode {
  static const int CONTINUATION = 0;
  static const int TEXT = 1;
  static const int BINARY = 2;
  static const int RESERVED_3 = 3;
  static const int RESERVED_4 = 4;
  static const int RESERVED_5 = 5;
  static const int RESERVED_6 = 6;
  static const int RESERVED_7 = 7;
  static const int CLOSE = 8;
  static const int PING = 9;
  static const int PONG = 10;
  static const int RESERVED_B = 11;
  static const int RESERVED_C = 12;
  static const int RESERVED_D = 13;
  static const int RESERVED_E = 14;
  static const int RESERVED_F = 15;
}

enum _WebSocketTrafficDirection {
  inbound('in'),
  outbound('out');

  const _WebSocketTrafficDirection(this.value);
  final String value;
}

/// Emits WebSocket timeline events.
/// [_enabled] checks whether WebSocket timeline logging is currently enabled.
///
/// Records lightweight frame and lifecycle metadata for WebSocket activity,
/// including send, receive, ping, pong, close, and error events.
///
/// Uses [_connectionId] to correlate events for a given WebSocket connection and
/// serialized payload contents to minimize profiling overhead and memory usage.
class _WebSocketTimelineLogger {









  final int _connectionId;



  _WebSocketTimelineLogger(this._connectionId)
    ;



  external static TimelineTask? startConnect(Uri uri) ;













  external static void finishConnect(
    TimelineTask? timeline, {
    Map<String, Object?>? arguments,
  }) ;











  external void logSend(int opcode, int bytes) ;












  external void logReceive(int opcode, int bytes) ;












  external void logPing(int bytes, _WebSocketTrafficDirection direction) ;











  external void logPong(int bytes, _WebSocketTrafficDirection direction) ;











  external void logClose({
    int? closeCode,
    String? reason,
    _WebSocketTrafficDirection? direction,
  }) ;












  external void logError(Object error) ;







  external static String opcodeName(int opcode) ;







}

class _EncodedString {
  final List<int> bytes;
  _EncodedString(this.bytes);
}

/// Stores the header and integer value derived from negotiation of
/// client_max_window_bits and server_max_window_bits. headerValue will be
/// set in the Websocket response headers.
class _CompressionMaxWindowBits {
  String headerValue;
  int maxWindowBits;
  _CompressionMaxWindowBits(this.headerValue, this.maxWindowBits);
  external String toString() ;
}

/// The web socket protocol transformer handles the protocol byte stream
/// which is supplied through the `handleData`. As the protocol is processed,
/// it'll output frame data as either a List<int> or String.
///
/// Important information about usage: Be sure you use cancelOnError, so the
/// socket will be closed when the processor encounter an error. Not using it
/// will lead to undefined behaviour.
class _WebSocketProtocolTransformer
    extends
        StreamTransformerBase<
          List<int>,
          dynamic /*List<int>|_WebSocketPing|_WebSocketPong*/
        >
    implements EventSink<List<int>> {
  static const int START = 0;
  static const int LEN_FIRST = 1;
  static const int LEN_REST = 2;
  static const int MASK = 3;
  static const int PAYLOAD = 4;
  static const int CLOSED = 5;
  static const int FAILURE = 6;
  static const int FIN = 0x80;
  static const int RSV1 = 0x40;
  static const int RSV2 = 0x20;
  static const int RSV3 = 0x10;
  static const int OPCODE = 0xF;












  int closeCode ;
  String closeReason ;



  final bool _serverSide;



  final int _maxPayloadLength;

  final _WebSocketPerMessageDeflate? _deflate;
  final _WebSocketTimelineLogger? _timelineLogger;
  final _WebSocketProfileData? _profile;
  _WebSocketProtocolTransformer([
    this._serverSide = false,
    this._deflate,
    this._maxPayloadLength = _kDefaultWebSocketMaxPayloadLength,
    this._timelineLogger,
    this._profile,
  ]);

  external Stream<dynamic /*List<int>|_WebSocketPing|_WebSocketPong*/> bind(
    Stream<List<int>> stream,
  ) ;









  external void addError(Object error, [StackTrace? stackTrace]) ;





  external void close() ;



  /// Process data received from the underlying communication channel.
  external void add(List<int> bytes) ;















































































































































































































































































































































}

class _WebSocketPing {
  final List<int>? payload;
  _WebSocketPing([this.payload]);
}

class _WebSocketPong {
  final List<int>? payload;
  _WebSocketPong([this.payload]);
}

typedef /*String|Future<String>*/ _ProtocolSelector = Function(
  List<String> protocols,
);

class _WebSocketTransformerImpl
    extends StreamTransformerBase<HttpRequest, WebSocket>
    implements WebSocketTransformer {



  final _ProtocolSelector? _protocolSelector;
  final CompressionOptions _compression;
  final int _maxPayloadLength;

  _WebSocketTransformerImpl(
    this._protocolSelector,
    this._compression, [
    this._maxPayloadLength = _kDefaultWebSocketMaxPayloadLength,
  ]);

  external Stream<WebSocket> bind(Stream<HttpRequest> stream) ;
























































































































































































}

class _WebSocketPerMessageDeflate {
  bool serverNoContextTakeover;
  bool clientNoContextTakeover;
  int clientMaxWindowBits;
  int serverMaxWindowBits;
  bool serverSide;

  int maxPayloadLength;

  RawZLibFilter? decoder;
  RawZLibFilter? encoder;

  _WebSocketPerMessageDeflate({
    this.clientMaxWindowBits = _WebSocketImpl.DEFAULT_WINDOW_BITS,
    this.serverMaxWindowBits = _WebSocketImpl.DEFAULT_WINDOW_BITS,
    this.serverNoContextTakeover = false,
    this.clientNoContextTakeover = false,
    this.serverSide = false,
    this.maxPayloadLength = _kDefaultWebSocketMaxPayloadLength,
  });











  external Uint8List processIncomingMessage(List<int> msg) ;






























  external List<int> processOutgoingMessage(List<int> msg) ;














































}

// TODO(ajohnsen): Make this transformer reusable.
class _WebSocketOutgoingTransformer
    extends StreamTransformerBase<dynamic, List<int>>
    implements EventSink {
  final _WebSocketImpl webSocket;




  _WebSocketOutgoingTransformer(this.webSocket)
    ;

  external Stream<List<int>> bind(Stream stream) ;











  external void add(message) ;


























































  external void addError(Object error, [StackTrace? stackTrace]) ;





  external void close() ;
























  external void addFrame(int opcode, List<int>? data) ;












  external static Iterable<List<int>> createFrame(
    int opcode,
    List<int>? data,
    bool serverSide,
    bool compressed,
  ) ;



























































































}

class _WebSocketConsumer implements StreamConsumer {
  final _WebSocketImpl webSocket;
  final Socket socket;







  _WebSocketConsumer(this.webSocket, this.socket);
















































































  external Future addStream(Stream stream) ;





















  external Future close() ;







  external void add(data) ;








  external void closeSocket() ;




}

class _WebSocketImpl extends Stream with _ServiceObject implements WebSocket {
  // Use default Map so we keep order.

  static const int DEFAULT_WINDOW_BITS = 15;
  static const String PER_MESSAGE_DEFLATE = "permessage-deflate";

  final String? protocol;





  final Socket _socket;
  final bool _serverSide;

















  external static Future<WebSocket> connect(
    String url,
    Iterable<String>? protocols,
    Map<String, dynamic>? headers, {
    CompressionOptions compression = CompressionOptions.compressionDefault,
    HttpClient? customClient,
    int maxPayloadLength = _kDefaultWebSocketMaxPayloadLength,
  }) ;









































































































































  external static _WebSocketPerMessageDeflate? negotiateClientCompression(
    HttpClientResponse response,
    CompressionOptions compression, {
    int maxPayloadLength = _kDefaultWebSocketMaxPayloadLength,
  }) ;


































  _WebSocketImpl._fromSocket(
    this._socket,
    this.protocol,
    CompressionOptions compression, [
    this._serverSide = false,
    _WebSocketPerMessageDeflate? deflate,
    int maxPayloadLength = _kDefaultWebSocketMaxPayloadLength,
    Uri? connectionUri,
  ])  ;



























































































  external StreamSubscription listen(
    void onData(message)?, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) ;








  external Duration? get pingInterval ;

  external void set pingInterval(Duration? interval) ;




















  external int get readyState ;

  external String get extensions ;
  external int? get closeCode ;
  external String? get closeReason ;

  external void add(data) ;



  external void addUtf8Text(List<int> bytes) ;





  external void addError(Object error, [StackTrace? stackTrace]) ;



  external Future addStream(Stream stream) ;
  external Future get done ;

  external Future close([int? code, String? reason]) ;

































  external static String? get userAgent ;

  external static set userAgent(String? userAgent) ;



























}
