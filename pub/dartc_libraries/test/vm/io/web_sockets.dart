import 'dart:async';
import 'dart:convert';
import 'dart:io' as vm;
import 'dart:typed_data';

import 'package:dartc_libraries/io/io.dart';

/// What RFC 6455 and RFC 7692 say, and the documentation comments of dart:io
/// about web sockets, each against those of the VM too.
Future<void> main() async {
  // Unless all is done.
  exitCode = 1;
  await examples();
  await failures();
  await ourServer();
  await ourClient();
  await agreements();
  await pings();
  await refused();
  exitCode = 0;
}

final local = InternetAddress.loopbackIPv4;

/// A web socket of a server, and the bytes that its client sends and gets.
Future<(WebSocket, Socket, StreamIterator<Uint8List>)> open({
  int most = 1 << 20,
}) async {
  final server = await ServerSocket.bind(local, 0);
  final here = Socket.connect(local, server.port);
  final there = await server.first;
  final socket = await here;
  return (
    WebSocket.fromUpgradedSocket(
      there,
      serverSide: true,
      maxPayloadLength: most,
    ),
    socket,
    StreamIterator(socket),
  );
}

/// [Section 5.7](https://www.rfc-editor.org/rfc/rfc6455#section-5.7)
Future<void> examples() async {
  final (webSocket, peer, answers) = await open();
  final messages = StreamIterator<Object?>(webSocket);
  Future<void> get(Object? expected) async {
    assert(await messages.moveNext());
    final message = messages.current;
    assert(
      message is List<int> ? '$message' == '$expected' : message == expected,
      '$message',
    );
  }

  const hello = [0x37, 0xfa, 0x21, 0x3d, 0x7f, 0x9f, 0x4d, 0x51, 0x58];
  // One byte at a time.
  for (final byte in [0x81, 0x85, ...hello]) {
    peer.add([byte]);
    await peer.flush();
  }
  await get('Hello');
  // In parts, with a ping between them.
  peer
    ..add([0x01, 0x83, 0, 0, 0, 0, 0x48, 0x65, 0x6c])
    ..add([0x89, 0x85, ...hello])
    ..add([0x80, 0x82, 0, 0, 0, 0, 0x6c, 0x6f]);
  await get('Hello');
  await answers.moveNext();
  assert('${answers.current}' == '${[0x8a, 5, ...ascii.encode('Hello')]}');
  for (final (length, head) in [
    (256, [0x82, 0xfe, 1, 0]),
    (65536, [0x82, 0xff, 0, 0, 0, 0, 0, 1, 0, 0]),
  ]) {
    final data = [for (var i = 0; i < length; i++) i & 0xff];
    const mask = [1, 2, 3, 4];
    peer
      ..add([...head, ...mask])
      ..add([for (var i = 0; i < length; i++) data[i] ^ mask[i & 3]]);
    await get(data);
  }
  webSocket.add('Hello');
  await answers.moveNext();
  assert('${answers.current}' == '${[0x81, 5, ...ascii.encode('Hello')]}');

  peer.add([0x88, 0x84, 0, 0, 0, 0, 0x0b, 0xb8, 0x6f, 0x6b]);
  assert(!await messages.moveNext());
  assert(webSocket.closeCode == 3000 && webSocket.closeReason == 'ok');
  await answers.moveNext();
  assert('${answers.current}' == '${[0x88, 2, 0x0b, 0xb8]}');
  assert(!await answers.moveNext());
  await peer.close();
}

/// What ends the connection, and with which code.
Future<void> failures() async {
  for (final (code, bytes) in [
    // A frame without a mask, a reserved bit, an unknown frame.
    (1002, [0x81, 0]),
    (1002, [0xc1, 0x80, 0, 0, 0, 0]),
    (1002, [0x83, 0x80, 0, 0, 0, 0]),
    // A ping in parts, a continuation of nothing.
    (1002, [0x09, 0x80, 0, 0, 0, 0]),
    (1002, [0x80, 0x80, 0, 0, 0, 0]),
    // Half a character.
    (1007, [0x81, 0x81, 0, 0, 0, 0, 0xc3]),
    // More than the most, and a code that nobody may send.
    (1002, [0x82, 0xfe, 0x01, 0, 0, 0, 0, 0]),
    (1002, [0x88, 0x82, 0, 0, 0, 0, 0x03, 0xed]),
  ]) {
    final (webSocket, peer, answers) = await open(most: 255);
    peer.add(bytes);
    assert(await webSocket.isEmpty);
    await answers.moveNext();
    final answer = answers.current;
    assert(answer[0] == 0x88 && answer[2] << 8 | answer[3] == code, '$bytes');
    assert(webSocket.closeCode == code);
    await peer.close();
    peer.destroy();
  }
  final (webSocket, peer, _) = await open();
  peer.destroy();
  assert(await webSocket.isEmpty);
  assert(webSocket.closeCode == WebSocketStatus.abnormalClosure);
}

final messages = <Object>[
  '',
  'small',
  'é' * 5000,
  Uint8List(0),
  Uint8List.fromList([for (var i = 0; i < 70000; i++) i * i >> 5 & 0xff]),
  Uint8List(200000),
];

bool same(Object? left, Object right) => left is List<int> && right is List<int>
    ? base64.encode(left) == base64.encode(right)
    : left == right;

/// The client of the VM.
Future<void> ourServer() async {
  final server = await HttpServer.bind(local, 0);
  server
      .transform(WebSocketTransformer(protocolSelector: (all) async => all[1]))
      .listen((webSocket) async {
        assert(webSocket.protocol == 'b');
        await webSocket.addStream(webSocket);
        await webSocket.close();
      });
  for (final options in [
    vm.CompressionOptions.compressionDefault,
    vm.CompressionOptions.compressionOff,
    const vm.CompressionOptions(
      clientNoContextTakeover: true,
      serverNoContextTakeover: true,
      serverMaxWindowBits: 10,
    ),
  ]) {
    final webSocket = await vm.WebSocket.connect(
      'ws://${local.address}:${server.port}/',
      protocols: ['a', 'b'],
      compression: options,
    );
    assert(webSocket.protocol == 'b');
    messages.followedBy(messages).forEach(webSocket.add);
    var count = 0;
    await for (final Object? message in webSocket) {
      assert(same(message, messages[count % messages.length]));
      if (++count == messages.length * 2) await webSocket.close(4000, 'end');
    }
    assert(count == messages.length * 2);
  }
  await server.close();
}

/// The server of the VM.
Future<void> ourClient() async {
  final server = await vm.HttpServer.bind(vm.InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    assert(request.headers.value('x') == 'y');
    assert(request.headers.value('authorization') == 'Basic YTpi');
    assert(request.headers['sec-websocket-version']!.single == '13');
    final webSocket = await vm.WebSocketTransformer.upgrade(
      request,
      compression: request.uri.path == '/off'
          ? vm.CompressionOptions.compressionOff
          : vm.CompressionOptions.compressionDefault,
    );
    await webSocket.addStream(webSocket);
    await webSocket.close(4001, 'bye');
  });
  for (final path in ['/on', '/off']) {
    final webSocket = await WebSocket.connect(
      'ws://a:b@${local.address}:${server.port}$path',
      headers: {'x': 'y', 'sec-websocket-version': 1},
    );
    assert(webSocket.extensions.isEmpty == (path == '/off'));
    messages.followedBy(messages).forEach(webSocket.add);
    var count = 0;
    await for (final Object? message in webSocket) {
      assert(same(message, messages[count % messages.length]));
      if (++count == messages.length * 2) webSocket.close().ignore();
    }
    assert(count == messages.length * 2);
    await webSocket.done;
    assert(webSocket.readyState == WebSocket.closed);
  }
  await server.close();
}

/// [RFC 7692, 7.1](https://www.rfc-editor.org/rfc/rfc7692#section-7.1)
Future<void> agreements() async {
  final server = await HttpServer.bind(local, 0);
  server.listen((request) async {
    final webSocket = await WebSocketTransformer.upgrade(request);
    await webSocket.close();
  });
  for (final (offer, expected) in [
    ('permessage-deflate', 'permessage-deflate'),
    ('x, permessage-deflate; y, permessage-deflate', 'permessage-deflate'),
    (
      'permessage-deflate; server_max_window_bits=9; client_max_window_bits; '
          'client_no_context_takeover',
      'permessage-deflate; client_no_context_takeover; '
          'server_max_window_bits=9',
    ),
    ('permessage-deflate; server_max_window_bits=16', null),
    ('permessage-deflate; server_max_window_bits', null),
  ]) {
    final socket = await Socket.connect(local, server.port);
    socket.write(
      'GET / HTTP/1.1\r\nHost: a\r\nConnection: keep-alive, Upgrade\r\n'
      'Upgrade: WebSocket\r\nSec-WebSocket-Version: 13\r\n'
      'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n'
      'Sec-WebSocket-Extensions: $offer\r\n\r\n',
    );
    final answer = latin1.decode(await socket.first);
    assert(answer.startsWith('HTTP/1.1 101 '));
    // The example of RFC 6455, 1.3.
    assert(answer.contains('s3pPLMBiTxaQ9kYGzzhZRbK+xOo='));
    assert(
      expected == null
          ? !answer.contains('extensions')
          : answer.contains('extensions: $expected\r\n'),
      answer,
    );
    socket.destroy();
  }
  await server.close();
}

Future<void> pings() async {
  final (alive, peer, answers) = await open();
  alive.pingInterval = const Duration(milliseconds: 20);
  for (var i = 0; i < 3; i++) {
    await answers.moveNext();
    assert('${answers.current}' == '[137, 0]');
    peer.add([0x8a, 0x80, 0, 0, 0, 0]);
  }
  // From here on nobody answers.
  assert(await alive.isEmpty);
  assert(alive.closeCode == WebSocketStatus.goingAway);
  peer.destroy();
}

Future<void> refused() async {
  final server = await HttpServer.bind(local, 0);
  server.listen((request) async {
    assert(
      !WebSocketTransformer.isUpgradeRequest(request) ||
          request.uri.path == '/no',
    );
    if (request.uri.path == '/no') {
      request.response.statusCode = 403;
      await request.response.close();
      return;
    }
    try {
      await WebSocketTransformer.upgrade(request);
      assert(false, 'No error');
    } on WebSocketException {
      // The client hears of it.
    }
  });
  try {
    await WebSocket.connect('ws://${local.address}:${server.port}/no');
    assert(false, 'No error');
  } on WebSocketException catch (failure) {
    assert(failure.httpStatusCode == 403);
  }
  // A key is 16 bytes in base64.
  for (final key in [
    'dGhlIHNhbXBsZSBub25jZQ=',
    'dGhlIHNhbXBsZSBub25j!Q==',
    'AAAAAAAAAAAAAAAAAAAAAAAA',
  ]) {
    final socket = await Socket.connect(local, server.port);
    socket.write(
      'GET / HTTP/1.1\r\nHost: a\r\nConnection: Upgrade\r\n'
      'Upgrade: websocket\r\nSec-WebSocket-Version: 13\r\n'
      'Sec-WebSocket-Key: $key\r\n\r\n',
    );
    final answer = latin1.decode(await socket.first);
    assert(answer.startsWith('HTTP/1.1 500 '), answer);
    socket.destroy();
  }
  final client = HttpClient()..findProxy = null;
  final request = await client.get(local.address, server.port, '/');
  final response = await request.close();
  assert(response.statusCode == 500);
  client.close();
  await server.close();
}
