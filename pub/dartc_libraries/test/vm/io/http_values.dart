import 'dart:async';
import 'dart:io';

/// What the documentation comments of dart:io say about the parts of a message
/// and the state of a server.
Future<void> main() async {
  // Unless all is done.
  exitCode = 1;
  await connections();
  await sessions();
  await headers();
  await redirects();
  await bearers();
  await compression();
  exitCode = 0;
}

final local = InternetAddress.loopbackIPv4;

Future<HttpServer> serve(FutureOr<void> Function(HttpRequest) answer) async =>
    (await HttpServer.bind(local, 0))..listen(answer);

Future<HttpClientResponse> get(
  HttpClient client,
  HttpServer server, [
  void Function(HttpClientRequest)? change,
]) async {
  final request = await client.get(local.address, server.port, '/a');
  change?.call(request);
  return request.close();
}

String countsOf(HttpServer server) {
  final counts = server.connectionsInfo();
  return '${counts.total} ${counts.active} ${counts.idle} ${counts.closing}';
}

Future<void> connections() async {
  final counts = <String>[];
  late final HttpServer server;
  server = await serve((request) {
    counts.add(countsOf(server));
    final info = request.connectionInfo!;
    assert(info.remoteAddress == local && info.localPort == server.port);
    request.response.write('${request.protocolVersion} ${info.remotePort}');
    return request.response.close();
  });
  assert(countsOf(server) == '0 0 0 0');
  final client = HttpClient()..findProxy = null;
  final response = await get(client, server);
  final text = String.fromCharCodes(await response.expand((e) => e).toList());
  assert(text == '1.1 ${response.connectionInfo!.localPort}');
  assert(response.connectionInfo!.remotePort == server.port);
  assert(counts.single == '1 1 0 0' && countsOf(server) == '1 0 1 0');
  client.close();
  await server.close();
}

Future<void> sessions() async {
  final ids = <String>[], fresh = <bool>[];
  final timedOut = Completer<void>();
  final server = await serve((request) {
    final session = request.session;
    ids.add(session.id);
    fresh.add(session.isNew);
    if (ids.length == 2) session.destroy();
    session.onTimeout = timedOut.complete;
    return request.response.close();
  });
  server.sessionTimeout = 1;
  final client = HttpClient()..findProxy = null;
  Cookie? cookie;
  for (var i = 0; i < 3; i++) {
    final response = await get(client, server, (request) {
      if (cookie case final cookie?) request.cookies.add(cookie);
    });
    cookie = response.cookies.firstOrNull ?? cookie;
    await response.drain<void>();
  }
  assert('$fresh' == '[true, false, true]');
  assert(ids[0] == ids[1] && ids[1] != ids[2] && cookie!.value == ids[2]);
  assert(cookie!.name == 'DARTSESSID');
  await timedOut.future;
  client.close();
  await server.close();
}

Future<void> headers() async {
  final since = DateTime.utc(1994, 11, 6, 8, 49, 37);
  final server = await serve((request) {
    assert(request.headers.ifModifiedSince == since);
    final response = request.response;
    response.headers
      ..add('a', '1')
      ..add('a', '2')
      ..add('b', '1')
      ..add('b', '2')
      ..noFolding('b')
      ..noFolding('c')
      ..add('c', ['1', '2']);
    assert('${response.headers}'.contains('a: 1, 2\r\nb: 1\r\nb: 2\r\n'));
    assert('${response.headers}'.contains('c: 1\r\nc: 2\r\n'));
    response.cookies.add(Cookie('c', 'd'));
    response.headers.chunkedTransferEncoding = false;
    assert(response.headers.value('transfer-encoding') == null);
    response.headers.chunkedTransferEncoding = true;
    assert(response.headers.value('transfer-encoding') == 'chunked');
    response.write('x');
    return response.close();
  });
  final client = HttpClient()..findProxy = null;
  final response = await get(client, server, (request) {
    request.headers.ifModifiedSince = since;
    assert(
      request.headers.value('if-modified-since') ==
          'Sun, 06 Nov 1994 08:49:37 GMT',
    );
  });
  assert(
    '${response.headers['a']} ${response.headers['b']}' == '[1, 2] [1, 2]',
  );
  assert(response.headers.chunkedTransferEncoding);
  assert('${response.cookies.single}'.startsWith('c=d'));
  await response.drain<void>();
  client.close();
  await server.close();
}

Future<void> redirects() async {
  final server = await serve(
    (request) => request.uri.path == '/a'
        ? request.response.redirect(Uri.parse('/b'), status: 303)
        : request.response.close(),
  );
  final client = HttpClient()..findProxy = null;
  final response = await get(client, server);
  final RedirectInfo(:statusCode, :method, :location) =
      response.redirects.single;
  assert(statusCode == 303 && method == 'GET' && location.path == '/b');
  await response.drain<void>();
  client.close();
  await server.close();
}

/// Credentials that are known before a request spare one that fails.
Future<void> bearers() async {
  final sent = <String?>[];
  final server = await serve((request) {
    sent.add(request.headers.value('authorization'));
    return request.response.close();
  });
  final client = HttpClient()
    ..findProxy = null
    ..addCredentials(
      Uri.http('${local.address}:${server.port}'),
      'x',
      HttpClientBearerCredentials('token'),
    );
  await (await get(client, server)).drain<void>();
  assert(sent.single == 'Bearer token');
  client.close();
  await server.close();
}

Future<void> compression() async {
  final server = await serve((request) {
    request.response.write('x' * 100);
    return request.response.close();
  });
  server.autoCompress = true;
  final client = HttpClient()..findProxy = null;
  final expanded = await get(client, server);
  assert(expanded.compressionState == .decompressed);
  assert(await expanded.expand((e) => e).length == 100);
  client.autoUncompress = false;
  final plain = await get(
    client,
    server,
    (request) => request.headers.removeAll('accept-encoding'),
  );
  assert(plain.compressionState == .notCompressed);
  assert(await plain.expand((e) => e).length == 100);
  final packed = await get(client, server);
  assert(packed.compressionState == .compressed);
  final body = await packed.expand((e) => e).toList();
  assert(String.fromCharCodes(gzip.decode(body)) == 'x' * 100);
  client.close();
  await server.close();
}
