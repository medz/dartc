import 'dart:async';
import 'dart:convert';
import 'dart:io' as vm;

import 'package:dartc_libraries/digests.dart';
import 'package:dartc_libraries/io/io.dart';

/// What RFC 9110 and RFC 9112 say about messages, and the documentation
/// comments of dart:io about servers and clients, each against the client and
/// server of the VM too.
Future<void> main() async {
  // Unless all is done.
  exitCode = 1;
  dates();
  texts();
  await requests();
  await refusals();
  await continuation();
  await otherClient();
  await otherServer();
  await reuse();
  await sessions();
  await overrides();
  await answers();
  await redirects();
  await digest();
  await proxies();
  await secure();
  await endings();
  exitCode = 0;
}

final local = InternetAddress.loopbackIPv4;

Future<HttpServer> serve(FutureOr<void> Function(HttpRequest) answer) async =>
    (await HttpServer.bind(local, 0))..listen(answer);

Future<String> textOf(Stream<List<int>> body) =>
    body.cast<List<int>>().transform(utf8.decoder).join();

/// All that a server answers to [sent], up to the end of the connection.
Future<String> exchange(HttpServer server, String sent) async {
  final socket = await Socket.connect(local, server.port);
  socket.write(sent);
  final all = await textOf(socket);
  await socket.close();
  return all;
}

void dates() {
  // The three forms of RFC 9110, section 5.6.7.
  final date = DateTime.utc(1994, 11, 6, 8, 49, 37);
  assert(HttpDate.format(date) == 'Sun, 06 Nov 1994 08:49:37 GMT');
  assert(HttpDate.parse('Sun, 06 Nov 1994 08:49:37 GMT') == date);
  assert(HttpDate.parse('Sunday, 06-Nov-94 08:49:37 GMT') == date);
  assert(HttpDate.parse('Sun Nov  6 08:49:37 1994') == date);
  final cookie = Cookie.fromSetCookieValue(
    'a=b; Expires=Wednesday, 09-Nov-94 08:49:37 GMT; Path=x; Domain=.y.z; '
    'Max-Age=1x; SameSite=lax; Other',
  );
  assert(cookie.expires == DateTime.utc(1994, 11, 9, 8, 49, 37));
  assert(cookie.path == null && cookie.domain == 'y.z');
  assert(cookie.maxAge == null && cookie.sameSite == SameSite.lax);
  final type = ContentType.parse('Multipart/Mixed; Boundary="a;B \\" c"');
  assert(type.mimeType == 'multipart/mixed');
  assert(type.parameters['boundary'] == 'a;B " c');
  assert('$type' == 'multipart/mixed; boundary="a;B \\" c"');
}

/// Texts that are read by their grammar: `Max-Age` of RFC 6265, a bearer token
/// of RFC 6750, and the variables that name a proxy.
void texts() {
  int? age(String value) =>
      Cookie.fromSetCookieValue('a=b; Max-Age=$value').maxAge;
  assert(age('12') == 12 && age('-1') == -1);
  assert(['', '-', '+1', '0x1', '1-2'].every((value) => age(value) == null));
  for (final token in ['a', 'AZaz09-._~+/', 'a==']) {
    HttpClientBearerCredentials(token);
  }
  for (final token in ['', '=', 'a=b', 'a b', 'a\n', 'é']) {
    try {
      HttpClientBearerCredentials(token);
      assert(false, token);
    } on ArgumentError {
      // It is no token.
    }
  }
  String proxy(String named, [String without = '']) =>
      HttpClient.findProxyFromEnvironment(
        Uri.parse('http://[::1]/'),
        environment: {'http_proxy': named, 'no_proxy': without},
      );
  assert(proxy('http://a:8/') == 'PROXY a:8');
  assert(proxy('a') == 'PROXY a:1080');
  assert(proxy('socks://user@a:8') == 'PROXY user@a:8');
  assert(proxy('a', '[::1]') == 'DIRECT');
  assert(proxy('a', 'b, *') == 'DIRECT');
}

/// Requests one after another on a connection, the first of which came before
/// the answers.
Future<void> requests() async {
  final server = await serve((request) async {
    final body = await textOf(request);
    request.response.headers.clear();
    request.response.write('${request.method} ${request.requestedUri} $body');
    await request.response.close();
  });
  final text = await exchange(
    server,
    '\r\nGET /a?b HTTP/1.1\r\nHost: x:1\r\n\r\n'
    'POST /b HTTP/1.1\r\nhost: y\r\nTransfer-Encoding: chunked\r\n\r\n'
    '3\r\nabc\r\n0A;x="y"\r\n0123456789\r\n0\r\nTrailer: z\r\n\r\n'
    'PUT http://z/c HTTP/1.1\nhost:z\ncontent-length: 2\n\nde'
    'GET /d HTTP/1.0\r\n\r\n',
  );
  final parts = text.split('HTTP/1.1 200 OK\r\n');
  assert(parts.length == 5);
  assert(parts[1].contains('transfer-encoding: chunked\r\n'));
  assert(parts[1].endsWith('\r\n\r\n13\r\nGET http://x:1/a?b \r\n0\r\n\r\n'));
  assert(parts[2].endsWith('1d\r\nPOST http://y/b abc0123456789\r\n0\r\n\r\n'));
  assert(parts[3].endsWith('PUT http://z/c de\r\n0\r\n\r\n'));
  // Version 1.0 knows no chunks, and ends the connection.
  assert(parts[4].endsWith('\r\n\r\nGET http://127.0.0.1:${server.port}/d '));
  await server.close();
}

/// What a server must not take.
Future<void> refusals() async {
  final server = await serve((request) {
    assert(false, "${request.uri}");
  });
  for (final request in [
    'GET / HTTP/1.1\r\n\r\n',
    'GET / HTTP/1.1\r\nHost: a\r\nHost: b\r\n\r\n',
    'GET /\r\n\r\n',
    'GET / HTTP/1.1\r\nHost: a\r\nx : y\r\n\r\n',
    'GET / HTTP/1.1\r\nHost: a\r\n: y\r\n\r\n',
    'GET / HTTP/1.1\r\nHost: a\r\nx: \x00\r\n\r\n',
    'POST / HTTP/1.1\r\nHost: a\r\nContent-Length: 1, 2\r\n\r\n',
    'POST / HTTP/1.1\r\nHost: a\r\nContent-Length: +1\r\n\r\n',
    'POST / HTTP/1.1\r\nHost: a\r\nContent-Length: 1\r\n'
        'Transfer-Encoding: chunked\r\n\r\n',
    'POST / HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: gzip\r\n\r\n',
  ]) {
    final answer = await exchange(server, request);
    assert(answer.startsWith('HTTP/1.1 400 '), request);
  }
  await server.close();

  final failures = <Object>[];
  final broken = await serve((request) async {
    try {
      await request.drain<void>();
    } on HttpException catch (failure) {
      failures.add(failure);
    }
    await request.response.close();
  });
  const start = 'POST / HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: chunked\r\n';
  for (final body in ['g\r\n', '1\r\nabc', '\r\n', '-1\r\n']) {
    await exchange(broken, '$start\r\n$body');
  }
  assert(failures.length == 4);
  await broken.close();
}

/// [RFC 9110, 10.1.1](https://www.rfc-editor.org/rfc/rfc9110#section-10.1.1)
Future<void> continuation() async {
  final server = await serve((request) async {
    if (request.uri.path == '/yes') await request.drain<void>();
    await request.response.close();
  });
  for (final path in ['/yes', '/no']) {
    final socket = await Socket.connect(local, server.port);
    socket.write(
      'POST $path HTTP/1.1\r\nHost: a\r\nConnection: close\r\n'
      'Content-Length: 1\r\nExpect: 100-continue\r\n\r\n',
    );
    final all = StringBuffer();
    await for (final part in socket) {
      final text = utf8.decode(part);
      all.write(text);
      if (text.startsWith('HTTP/1.1 100 Continue\r\n\r\n')) socket.write('x');
    }
    assert('$all'.contains('HTTP/1.1 200 OK'));
    assert('$all'.contains(' 100 ') == (path == '/yes'));
    await socket.close();
  }
  await server.close();
}

/// The client of the VM and our server.
Future<void> otherClient() async {
  final data = List.generate(300000, (i) => i * i >> 3 & 0xff);
  final server = await serve((request) async {
    final body = await request.fold(
      BytesBuilder(),
      (all, part) => all..add(part),
    );
    request.response
      ..contentLength = request.uri.path == '/length' ? body.length : -1
      ..statusCode = 201
      ..reasonPhrase = 'Fine'
      ..cookies.add(Cookie('seen', request.cookies.single.value));
    request.session['count'] = 1;
    await request.response.addStream(Stream.value(body.takeBytes()));
    await request.response.close();
  });
  server.autoCompress = true;
  final client = vm.HttpClient()..findProxy = null;
  for (final path in ['/length', '/chunks']) {
    final request = await client.post(local.address, server.port, path);
    request.cookies.add(vm.Cookie('id', 'z'));
    await request.addStream(Stream.fromIterable([data, data]));
    final response = await request.close();
    assert(response.statusCode == 201 && response.reasonPhrase == 'Fine');
    assert(response.cookies.any((cookie) => cookie.name == 'DARTSESSID'));
    assert(response.cookies.any((cookie) => '$cookie'.startsWith('seen=z')));
    final isCompressed =
        response.compressionState ==
        vm.HttpClientResponseCompressionState.decompressed;
    assert(isCompressed == (path == '/chunks'));
    final body = [await for (final part in response) ...part];
    assert(body.length == 600000);
    for (var i = 0; i < body.length; i++) {
      assert(body[i] == data[i % data.length]);
    }
  }
  client.close();
  await server.close();
}

/// Our client and the server of the VM.
Future<void> otherServer() async {
  final server = await vm.HttpServer.bind(vm.InternetAddress.loopbackIPv4, 0);
  server
    ..autoCompress = true
    ..listen((request) async {
      final body = await textOf(request);
      request.response.write('${request.method} $body ${request.uri}');
      await request.response.close();
    });
  final client = HttpClient()..findProxy = null;
  final text = 'text ' * 50000;
  final post = await client.post(local.address, server.port, 'a?b=c#d');
  post.write(text);
  final answer = await post.close();
  assert(answer.compressionState == .decompressed);
  assert(await textOf(answer) == 'POST $text /a?b=c');
  final head = await (await client.head(
    local.address,
    server.port,
    '',
  )).close();
  assert(head.statusCode == 200 && await head.isEmpty);
  client.close();
  await server.close();
}

/// One connection for all, unless somebody needs more at a time.
Future<void> reuse() async {
  final ports = <int>{};
  final server = await serve((request) async {
    ports.add(request.connectionInfo!.remotePort);
    if (request.uri.path == '/close') {
      request.response.persistentConnection = false;
    }
    request.response.write('x');
    await request.response.close();
  });
  final client = HttpClient()..findProxy = null;
  Future<void> get(String path) async {
    final request = await client.get(local.address, server.port, path);
    await (await request.close()).drain<void>();
  }

  for (var i = 0; i < 3; i++) {
    await get('/');
  }
  assert(ports.length == 1);
  await get('/close');
  await get('/');
  assert(ports.length == 2);
  client.maxConnectionsPerHost = 2;
  await Future.wait([for (var i = 0; i < 9; i++) get('/')]);
  assert(ports.length == 3);
  client.close();
  await server.close();
}

/// Answers that only a socket gives.
/// A cookie tells the server which session a request belongs to. The client
/// connects as [HttpClient.connectionFactory] says.
Future<void> sessions() async {
  final server = await serve((request) {
    final session = request.session;
    request.response.write('${session.isNew} ${session['key']}');
    session['key'] = 1;
    return request.response.close();
  });
  final asked = <Uri>[];
  final client = HttpClient()
    ..connectionFactory = (url, proxyHost, proxyPort) {
      asked.add(url);
      return Socket.startConnect(local, server.port);
    };
  final url = Uri.parse('http://nowhere.invalid/');
  final first = await (await client.getUrl(url)).close();
  assert(await textOf(first) == 'true null');
  final second = await client.getUrl(url);
  second.cookies.add(first.cookies.single);
  assert(await textOf(await second.close()) == 'false 1');
  assert(asked.single == url);
  client.close();
  await server.close();
}

Future<void> overrides() async {
  final asked = _Asked();
  HttpOverrides.runWithHttpOverrides(() {
    HttpClient().close();
    final url = Uri.parse('http://a/b');
    assert(HttpClient.findProxyFromEnvironment(url) == 'DIRECT');
  }, asked);
  assert(asked.all.join(' ') == 'client http://a/b');
}

final class _Asked() extends HttpOverrides {
  final all = <String>[];

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    all.add('client');
    return super.createHttpClient(context);
  }

  @override
  String findProxyFromEnvironment(Uri url, Map<String, String>? environment) {
    all.add('$url');
    return super.findProxyFromEnvironment(url, const {});
  }
}

Future<void> answers() async {
  final texts = [
    // Without a length the connection ends the body.
    ('HTTP/1.1 200 OK\r\n\r\nabc', 200, 'abc'),
    (
      'HTTP/1.1 103 Early Hints\r\nx: y\r\n\r\n'
          'HTTP/1.1 204\r\nconnection: close\r\n\r\n',
      204,
      '',
    ),
    (
      'HTTP/1.1 404 Not Found\r\nx: a\r\n  b\r\ncontent-length: 1\r\n'
          'connection: close\r\n\r\nz',
      404,
      'z',
    ),
  ];
  final server = await ServerSocket.bind(local, 0);
  var turn = 0;
  server.listen((socket) {
    socket.listen((_) {
      if (turn < texts.length) socket.write(texts[turn].$1);
      socket.close();
    });
  });
  final client = HttpClient()..findProxy = null;
  for (final (_, status, body) in texts) {
    final request = await client.get(local.address, server.port, '');
    final response = await request.close();
    assert(response.statusCode == status);
    if (status == 404) assert(response.headers.value('x') == 'a b');
    assert(await textOf(response) == body);
    turn++;
  }
  final request = await client.get(local.address, server.port, '');
  await expectError<HttpException>(request.close());
  client.close();
  await server.close();
}

Future<void> expectError<T>(Future<Object?> future) async {
  try {
    await future;
  } catch (error) {
    assert(error is T, '$error');
    return;
  }
  assert(false, 'No error');
}

/// Who gets what tells about somebody.
Future<void> redirects() async {
  final server = await serve((request) async {
    if (request.uri.path == '/from') {
      final host = request.uri.query;
      await request.response.redirect(
        Uri.parse('http://$host:${request.headers.port}/to'),
      );
    } else {
      final HttpHeaders(:value) = request.headers;
      request.response.write(
        '${value('authorization')} ${value('cookie')} ${value('x-y')}',
      );
      await request.response.close();
    }
  });
  final client = HttpClient()..findProxy = null;
  for (final (host, expected) in [
    ('127.0.0.1', 'secret a=b z'),
    ('localhost', 'null null z'),
  ]) {
    final request = await client.get(local.address, server.port, '/from?$host');
    request.headers
      ..set('authorization', 'secret')
      ..set('x-y', 'z');
    request.cookies.add(Cookie('a', 'b'));
    final response = await request.close();
    assert(response.redirects.single.location.host == host);
    assert(await textOf(response) == expected);
  }
  client.close();
  await server.close();
}

/// [RFC 7616, 3.4](https://www.rfc-editor.org/rfc/rfc7616#section-3.4)
Future<void> digest() async {
  String hash(String text) => [
    for (final byte in md5(utf8.encode(text)))
      byte.toRadixString(16).padLeft(2, '0'),
  ].join();
  final server = await serve((request) async {
    final text = request.headers.value('authorization');
    if (text == null) {
      request.response
        ..statusCode = 401
        ..headers.set(
          'www-authenticate',
          'Digest realm="a, b", nonce="n", qop="auth,auth-int", opaque="o"',
        );
    } else {
      final value = HeaderValue.parse(text, parameterSeparator: ',');
      final parameters = value.parameters;
      final parts = [
        for (final name in ['nonce', 'nc', 'cnonce', 'qop']) parameters[name],
      ];
      final expected = hash(
        '${hash('me:a, b:open')}:${parts.join(':')}:'
        '${hash('GET:${request.uri}')}',
      );
      assert(parameters['response'] == expected && parameters['opaque'] == 'o');
      request.response.write(parameters['nc']);
    }
    await request.response.close();
  });
  final client = HttpClient()
    ..findProxy = null
    ..addCredentials(
      Uri(scheme: 'http', host: local.address, port: server.port, path: '/p'),
      'a, b',
      HttpClientDigestCredentials('me', 'open'),
    );
  for (final (path, expected) in [('/p/1', '00000001'), ('/p', '00000002')]) {
    final request = await client.get(local.address, server.port, path);
    assert(await textOf(await request.close()) == expected);
  }
  final other = await client.get(local.address, server.port, '/');
  assert((await other.close()).statusCode == 401);
  client.close();
  await server.close();
}

/// A proxy for connections, that wants a password.
Future<void> proxies() async {
  final served = await files.server((request) async {
    request.response.write('behind ${request.uri}');
    await request.response.close();
  });
  final proxy = await serve((request) async {
    if (request.headers.value('proxy-authorization') == null) {
      request.response.statusCode = 407;
      request.response.headers.set('proxy-authenticate', 'Basic realm="r"');
      return request.response.close();
    }
    assert(request.method == 'CONNECT' && request.uri.host == 'localhost');
    final there = await Socket.connect(local, request.uri.port);
    final here = await request.response.detachSocket();
    here.addStream(there).whenComplete(here.close).ignore();
    there.addStream(here).whenComplete(there.close).ignore();
  });
  final client = HttpClient(context: files.trust)
    ..findProxy = (_) => 'PROXY 127.0.0.1:1; PROXY 127.0.0.1:${proxy.port}';
  client.authenticateProxy = (host, port, scheme, realm) async {
    assert(port == proxy.port && scheme == 'Basic' && realm == 'r');
    client.addProxyCredentials(
      host,
      port,
      'r',
      HttpClientBasicCredentials('a', 'b'),
    );
    return true;
  };
  final url = Uri.parse('https://localhost:${served.port}/x');
  final response = await (await client.getUrl(url)).close();
  assert(await textOf(response) == 'behind /x');
  client.close();
  await proxy.close();
  await served.close();
}

final files = Certificates();

/// A certificate for this system.
final class Certificates() {
  late final Directory home = Directory.systemTemp.createTempSync();

  late final void _made = _make();
  void _make() {
    final result = Process.runSync('openssl', [
      ...'req -x509 -newkey rsa:2048 -nodes -keyout key -out chain -days 9'
          .split(' '),
      ...['-subj', '/CN=localhost', '-addext', 'subjectAltName=DNS:localhost'],
      ...['-addext', 'extendedKeyUsage=serverAuth'],
    ], workingDirectory: home.path);
    assert(result.exitCode == 0, result.stderr);
  }

  SecurityContext get trust {
    _made;
    return SecurityContext()..setTrustedCertificates('${home.path}/chain');
  }

  Future<HttpServer> server(FutureOr<void> Function(HttpRequest) answer) async {
    _made;
    final context = SecurityContext()
      ..useCertificateChain('${home.path}/chain')
      ..usePrivateKey('${home.path}/key');
    return (await HttpServer.bindSecure(local, 0, context))..listen(answer);
  }
}

Future<void> secure() async {
  final server = await files.server((request) async {
    request.response.write(request.requestedUri);
    await request.response.close();
  });
  final url = Uri.parse('https://localhost:${server.port}/');
  final client = HttpClient(context: files.trust)..findProxy = null;
  final response = await (await client.getUrl(url)).close();
  assert(response.certificate != null);
  assert(await textOf(response) == '$url');
  client.close();

  final stranger = HttpClient()..findProxy = null;
  await expectError<CertificateException>(stranger.getUrl(url));
  stranger.badCertificateCallback = (certificate, host, port) =>
      certificate.subject.contains('localhost') && port == server.port;
  await (await (await stranger.getUrl(url)).close()).drain<void>();
  stranger.close();
  await server.close();
  files.home.deleteSync(recursive: true);
}

/// Requests and answers that do not end as planned.
Future<void> endings() async {
  final waiting = Completer<void>();
  final server = await serve((request) async {
    switch (request.uri.path) {
      case '/deadline':
        request.response
          ..write('x')
          ..deadline = const Duration(milliseconds: 50);
        await request.response.flush();
      case '/wait':
        waiting.complete();
        await request.response.done;
    }
  });
  final client = HttpClient()..findProxy = null;
  final late = await client.get(local.address, server.port, '/deadline');
  await expectError<HttpException>((await late.close()).drain<void>());

  final aborted = await client.get(local.address, server.port, '/wait');
  final answer = aborted.close();
  await waiting.future;
  aborted.abort(const FormatException());
  await expectError<FormatException>(answer);

  final forced = await client.get(local.address, server.port, '/');
  final last = forced.close();
  client.close(force: true);
  await expectError<HttpException>(last);
  await server.close(force: true);
}
