/// Programs that use the network, on local addresses only.
const networkPrograms = {
  'tcp': r'''
import 'dart:convert';
import 'dart:io';

Future<void> main() async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  print(server.port > 0);
  server.listen((client) async {
    final text = await utf8.decoder.bind(client).transform(const LineSplitter()).first;
    client.write('echo: $text');
    await client.close();
  });
  final socket = await Socket.connect('127.0.0.1', server.port);
  socket.write('hello\n');
  await socket.flush();
  print(await utf8.decoder.bind(socket).join());
  await socket.close();
  await server.close();
  print((await InternetAddress.lookup('localhost')).isNotEmpty);
  print(InternetAddress('::1').type);
}
''',
  'http and websockets': r'''
import 'dart:convert';
import 'dart:io';

Future<void> main() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    if (WebSocketTransformer.isUpgradeRequest(request)) {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen((message) {
        socket.add('got $message');
        socket.close();
      });
      return;
    }
    final body = await utf8.decoder.bind(request).join();
    request.response
      ..statusCode = 201
      ..headers.contentType = ContentType.json
      ..write(jsonEncode({'method': request.method, 'path': request.uri.path, 'body': body}));
    await request.response.close();
  });
  final client = HttpClient();
  final request = await client.postUrl(Uri.parse('http://127.0.0.1:${server.port}/a/b?x=1'));
  request.write('payload');
  final response = await request.close();
  print(response.statusCode);
  print(response.headers.contentType);
  print(await utf8.decoder.bind(response).join());
  final get = await client.getUrl(Uri.parse('http://localhost:${server.port}/'));
  final r2 = await get.close();
  print(await utf8.decoder.bind(r2).join());
  final ws = await WebSocket.connect('ws://127.0.0.1:${server.port}/ws');
  ws.add('hi');
  print(await ws.first);
  await ws.close();
  client.close();
  await server.close();
  try {
    await HttpClient().getUrl(Uri.parse('http://127.0.0.1:1/'));
  } catch (e) {
    print(e.runtimeType);
  }
}
''',
  'sockets': r'''
import 'dart:async';
import 'dart:convert';
import 'dart:io';

Future<void> attempt(String name, FutureOr<Object?> Function() work) async {
  try {
    print('$name: ${await work()}');
  } catch (e) {
    print('$name fails: ${e.runtimeType} ${e is SocketException ? e.osError?.message : e}');
  }
}

Future<void> main() async {
  final a = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
  final b = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
  print(a.send(utf8.encode('ping'), InternetAddress.loopbackIPv4, b.port));
  await for (final event in b) {
    if (event == RawSocketEvent.read) {
      final d = b.receive()!;
      print('${utf8.decode(d.data)} ${d.address.address} ${d.port == a.port}');
      break;
    }
  }
  a.close();
  b.close();
  await attempt('refused', () => Socket.connect('127.0.0.1', 1));
  final server = await ServerSocket.bind('127.0.0.1', 0);
  await attempt('in use', () => ServerSocket.bind('127.0.0.1', server.port));
  await attempt('shared', () async {
    final other = await ServerSocket.bind('127.0.0.1', server.port, shared: true);
    await other.close();
    return other.port == server.port;
  });
  await attempt('still shared', () async {
    final a = await ServerSocket.bind('127.0.0.1', 0, shared: true);
    final b = await ServerSocket.bind('127.0.0.1', a.port, shared: true);
    await a.close();
    try {
      await (await ServerSocket.bind('127.0.0.1', a.port)).close();
      return 'bound';
    } finally {
      await b.close();
    }
  });
  final done = Completer<String>();
  server.listen((client) {
    client.listen((data) => client.add(data), onDone: () {
      client.close();
      done.complete('peer closed');
    });
  });
  final raw = await RawSocket.connect(InternetAddress.loopbackIPv4, server.port);
  print(raw.remotePort == server.port);
  print(raw.remoteAddress.address);
  print(raw.setOption(SocketOption.tcpNoDelay, true));
  print(raw.getRawOption(RawSocketOption.fromBool(RawSocketOption.levelTcp, 1, true)).isNotEmpty);
  raw.writeEventsEnabled = true;
  final events = <RawSocketEvent>[];
  final echoed = <int>[];
  // What came until the peer closed, which is when the socket may go.
  final readClosed = Completer<Set<RawSocketEvent>>();
  final sub = raw.listen((event) {
    events.add(event);
    if (event == RawSocketEvent.write) raw.write(utf8.encode('abc'));
    if (event == RawSocketEvent.read) {
      echoed.addAll(raw.read()!);
      if (echoed.length == 3) {
        print(utf8.decode(echoed));
        raw.shutdown(SocketDirection.send);
      }
    }
    if (event == RawSocketEvent.readClosed) readClosed.complete(events.toSet());
  });
  print(await done.future);
  final seen = await readClosed.future;
  await sub.cancel();
  await raw.close();
  print(seen);
  await server.close();
  await attempt('lookup', () async => (await InternetAddress.lookup('localhost', type: InternetAddressType.IPv4)).first.address);
  await attempt('loopback', () async => (await NetworkInterface.list(includeLoopback: true)).any((i) => i.addresses.any((a) => a.isLoopback)));
  print(InternetAddress('127.0.0.1').rawAddress);
  print(InternetAddress.tryParse('fe80::1')?.type);
  print(InternetAddress.tryParse('nope'));
  print(InternetAddress.tryParse('fe80::1%1'));
  final long = InternetAddress('/tmp/${'a' * 120}', type: InternetAddressType.unix);
  await attempt('long bind', () => ServerSocket.bind(long, 0));
  await attempt('long connect', () => Socket.connect(long, 0));
  final path = '${Directory.systemTemp.path}/dartc-unix-${pid}.sock';
  final address = InternetAddress(path, type: InternetAddressType.unix);
  final unix = await ServerSocket.bind(address, 0, shared: true);
  final again = await ServerSocket.bind(address, 0, shared: true);
  await attempt('unshared', () => ServerSocket.bind(address, 0));
  void serve(Socket c) {
    c.write('unix [${c.remoteAddress.address}]');
    // What is not listened to would keep the program going.
    c.destroy();
  }
  unix.listen(serve);
  again.listen(serve);
  final u = await Socket.connect(address, 0);
  print(await utf8.decoder.bind(u).join());
  u.destroy();
  await unix.close();
  print(File(path).existsSync());
  await again.close();
  print(File(path).existsSync());
}
''',
};
