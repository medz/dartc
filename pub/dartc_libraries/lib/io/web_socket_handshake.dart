part of 'io.dart';

/// Turns requests into web sockets.
/// [RFC 6455, 4](https://www.rfc-editor.org/rfc/rfc6455#section-4)
final class _WebSocketTransformer(
  final dynamic Function(List<String> protocols)? _select,
  final CompressionOptions _compression,
  final int _most,
) extends StreamTransformerBase<HttpRequest, WebSocket>
    implements WebSocketTransformer {
  @override
  Stream<WebSocket> bind(Stream<HttpRequest> stream) {
    late final StreamController<WebSocket> sockets;
    late final StreamSubscription<HttpRequest> requests;
    sockets = StreamController(
      onListen: () => requests = stream.listen(
        (request) =>
            _upgrade(request).then(sockets.add, onError: sockets.addError),
        onError: sockets.addError,
        onDone: sockets.close,
      ),
      onPause: () => requests.pause(),
      onResume: () => requests.resume(),
      onCancel: () => requests.cancel(),
      sync: true,
    );
    return sockets.stream;
  }

  /// What a client that asks for a web socket wants to see again.
  static String? _keyOf(HttpRequest request) {
    final headers = request.headers;
    bool has(String name, String token) => (headers[name] ?? const <String>[])
        .expand((value) => value.split(','))
        .any((part) => part.trim().toLowerCase() == token);
    if (request.method != 'GET' ||
        !has(HttpHeaders.connectionHeader, 'upgrade') ||
        !has(HttpHeaders.upgradeHeader, 'websocket') ||
        !has('sec-websocket-version', '13')) {
      return null;
    }
    final keys = headers['sec-websocket-key'];
    return keys != null && keys.length == 1 && _isKey(keys.first)
        ? keys.first
        : null;
  }

  /// Whether [key] is 16 bytes in base64.
  static bool _isKey(String key) =>
      key.length == 24 &&
      key.endsWith('==') &&
      key.substring(0, 22).codeUnits.every(_isBase64);

  /// The answer to [key], which only somebody who knows web sockets gives.
  static String _answerTo(String key) => base64.encode(
    digests.sha1(ascii.encode('${key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11')),
  );

  Future<WebSocket> _upgrade(HttpRequest request) async {
    final response = request.response;
    final key = _keyOf(request);
    final String? protocol;
    try {
      if (key == null) {
        throw const WebSocketException('No request for a web socket');
      }
      protocol = await _protocolFor(request.headers);
    } catch (_) {
      response.statusCode = HttpStatus.internalServerError;
      response.close().ignore();
      rethrow;
    }
    final headers = response.headers;
    final accepted = _DeflateNegotiation.accept(request.headers, _compression);
    response.statusCode = HttpStatus.switchingProtocols;
    headers
      ..removeAll(HttpHeaders.contentTypeHeader)
      ..set(HttpHeaders.connectionHeader, 'Upgrade')
      ..set(HttpHeaders.upgradeHeader, 'websocket')
      ..set('sec-websocket-accept', _answerTo(key));
    if (protocol != null) headers.set('sec-websocket-protocol', protocol);
    if (accepted case (_, final answer)?) {
      headers.set('sec-websocket-extensions', answer);
    }
    return _WebSocket(
      await response.detachSocket(),
      protocol,
      isServer: true,
      deflate: accepted == null ? null : .of(accepted.$1, isServer: true),
      extensions: accepted?.$2 ?? '',
      most: _most,
    );
  }

  Future<String?> _protocolFor(HttpHeaders headers) async {
    final offered = [
      for (final value in headers['sec-websocket-protocol'] ?? const <String>[])
        for (final part in value.split(',')) part.trim(),
    ];
    final select = _select;
    if (select == null || offered.isEmpty) return null;
    final chosen = await select(offered) as String?;
    if (chosen != null && !offered.contains(chosen)) {
      throw WebSocketException('The protocol $chosen was not offered');
    }
    return chosen;
  }
}

/// The headers that the handshake sets itself.
const _ownHeaders = {
  HttpHeaders.connectionHeader,
  HttpHeaders.upgradeHeader,
  'sec-websocket-key',
  'sec-websocket-protocol',
  'sec-websocket-version',
};

Future<WebSocket> _connectWebSocket(
  String url,
  List<String> protocols,
  Map<String, dynamic> headers,
  CompressionOptions compression,
  HttpClient? client,
  int most,
) async {
  final uri = Uri.parse(url);
  if (!uri.isScheme('ws') && !uri.isScheme('wss')) {
    throw WebSocketException('The scheme of $url is neither ws nor wss');
  }
  if (!protocols.every(_isToken) ||
      protocols.toSet().length != protocols.length) {
    throw WebSocketException('Invalid protocols $protocols');
  }
  final used = client ?? (HttpClient()..userAgent = WebSocket.userAgent);
  try {
    final request = await used.openUrl(
      'GET',
      uri.replace(
        scheme: uri.isScheme('ws') ? 'http' : 'https',
        port: uri.hasPort ? uri.port : null,
      ),
    );
    headers.forEach((name, value) {
      if (!_ownHeaders.contains(name.toLowerCase())) {
        request.headers.set(name, value as Object);
      }
    });
    final random = Random.secure();
    final key = base64.encode([
      for (var i = 0; i < 16; i++) random.nextInt(256),
    ]);
    request
      ..followRedirects = false
      ..headers.set(HttpHeaders.connectionHeader, 'Upgrade')
      ..headers.set(HttpHeaders.upgradeHeader, 'websocket')
      ..headers.set('sec-websocket-key', key)
      ..headers.set('sec-websocket-version', '13');
    if (protocols.isNotEmpty) {
      request.headers.set('sec-websocket-protocol', protocols.join(', '));
    }
    if (compression.enabled) {
      request.headers.set(
        'sec-websocket-extensions',
        _DeflateNegotiation.offer(compression),
      );
    }
    final response = await request.close();
    final socket = await _socketOf(response, key, protocols);
    final terms = _DeflateNegotiation.chosen(response.headers, compression);
    return _WebSocket(
      socket,
      response.headers.value('sec-websocket-protocol'),
      isServer: false,
      deflate: terms == null ? null : .of(terms, isServer: false),
      extensions: response.headers.value('sec-websocket-extensions') ?? '',
      most: most,
    );
  } finally {
    if (client == null) used.close();
  }
}

/// The socket behind [response], if it agrees to a web socket.
Future<Socket> _socketOf(
  HttpClientResponse response,
  String key,
  List<String> protocols,
) async {
  final headers = response.headers;
  final String? problem;
  if (response.statusCode != HttpStatus.switchingProtocols) {
    problem = 'The server answered ${response.statusCode}';
  } else if (headers.value(HttpHeaders.upgradeHeader)?.toLowerCase() !=
          'websocket' ||
      headers.value('sec-websocket-accept') !=
          _WebSocketTransformer._answerTo(key)) {
    problem = 'The server does not know web sockets';
  } else if (headers.value('sec-websocket-protocol') case final chosen?
      when !protocols.contains(chosen)) {
    problem = 'The server chose the protocol $chosen, which was not offered';
  } else {
    problem = null;
  }
  final socket = await response.detachSocket();
  if (problem == null) return socket;
  socket.destroy();
  throw WebSocketException(problem, response.statusCode);
}
