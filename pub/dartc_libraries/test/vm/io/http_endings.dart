import 'dart:async';
import 'dart:convert';

import 'package:dartc_libraries/io/io.dart';

/// What the documentation comments of dart:io and RFC 9112 say about messages
/// that do not end as they should, or not soon.
Future<void> main() async {
  // Unless all is done.
  exitCode = 1;
  await endings();
  await echoes();
  await wrongLengths();
  await losses();
  await beginnings();
  exitCode = 0;
}

final local = InternetAddress.loopbackIPv4;

Future<HttpServer> serve(FutureOr<void> Function(HttpRequest) answer) async =>
    (await HttpServer.bind(local, 0))..listen(answer);

Future<String> textOf(Stream<List<int>> body) =>
    body.cast<List<int>>().transform(utf8.decoder).join();

Future<void> expectError<T>(Future<Object?> future) async {
  try {
    await future;
  } catch (error) {
    assert(error is T, '$error');
    return;
  }
  assert(false, 'No error');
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
  // Nothing has any effect on it now.
  final written = await client.post(local.address, server.port, '/');
  written
    ..write('x')
    ..abort()
    ..write('x');
  await written.flush();
  await expectError<HttpException>(written.close());

  final forced = await client.get(local.address, server.port, '/');
  final last = forced.close();
  client.close(force: true);
  await expectError<HttpException>(last);
  await server.close(force: true);
}

/// An answer can be made from the body of its request, as nothing drops that
/// before.
Future<void> echoes() async {
  final server = await serve((request) async {
    if (request.uri.path == '/both') {
      // Only one of them can tell where the body ends.
      request.response.headers
        ..set('content-length', 1)
        ..set('transfer-encoding', 'chunked');
    } else {
      request.response.contentLength = request.contentLength;
    }
    await request.cast<List<int>>().pipe(request.response);
  });
  final client = HttpClient()..findProxy = null;
  for (final (path, length) in [('/', 4), ('/', -1), ('/both', -1)]) {
    final request = await client.post(local.address, server.port, path);
    request.contentLength = length;
    request.write('text');
    final response = await request.close();
    assert(response.contentLength == length);
    assert(await textOf(response) == 'text');
  }
  client.close();
  await server.close();
}

/// Whoever writes a body of another length than it told hears of that once, and
/// the peer sees that something is missing.
Future<void> wrongLengths() async {
  final unheard = <Object>[];
  await runZonedGuarded(() async {
    late List<String> heard;
    void hear(String where, Future<void> future) => future.then(
      (_) => heard.add('$where over'),
      onError: (Object error) {
        assert(error is HttpException);
        heard.add('$where failed');
      },
    );
    final server = await serve((request) async {
      final HttpRequest(:response, :uri) = request;
      response.contentLength = 2;
      switch (uri.path) {
        case '/short':
          response.write('a');
          hear('close', response.close());
        case '/long':
          response.write('abc');
          hear('done', response.done);
          response.close().ignore();
        case '/stream':
          final body = Stream.value(utf8.encode('abc'));
          await expectError<HttpException>(response.addStream(body));
          hear('close', response.close());
        case '/flush':
          response.write('abc');
          await expectError<HttpException>(response.flush());
          heard.add('flush failed');
      }
    });
    final client = HttpClient()..findProxy = null;
    for (final (path, expected) in [
      ('/short', 'close failed'),
      ('/long', 'done failed'),
      ('/stream', 'close over'),
      ('/flush', 'flush failed'),
    ]) {
      heard = [];
      final request = await client.get(local.address, server.port, path);
      if (path == '/short') {
        final response = await request.close();
        assert(response.contentLength == 2);
        await expectError<HttpException>(response.drain<void>());
      } else {
        await expectError<HttpException>(request.close());
      }
      assert(heard.single == expected, '$path $heard');
    }
    await server.close();

    final failure = Completer<Object>();
    final other = await serve(
      (request) => request.listen(null, onError: failure.complete),
    );
    final request = await client.post(local.address, other.port, '/');
    request.contentLength = 2;
    request.write('a');
    await expectError<HttpException>(request.close());
    assert(await failure.future is HttpException);
    client.close();
    await other.close();
  }, (error, _) => unheard.add(error));
  assert(unheard.isEmpty, '$unheard');
}

/// An answer is over once nobody waits for it.
Future<void> losses() async {
  final overs = StreamController<String>();
  final server = await serve((request) {
    final HttpRequest(:response, :uri) = request;
    request.drain<void>().ignore();
    final timer = uri.path == '/'
        ? Timer.periodic(const Duration(milliseconds: 1), (_) {
            response.write('text ' * 999);
          })
        : null;
    response.done.then((_) {
      timer?.cancel();
      // It takes no more, and nobody hears of that.
      response.write('text');
      overs.add(uri.path);
    });
  });
  final over = StreamIterator(overs.stream);
  final client = HttpClient()..findProxy = null;
  final response = await (await client.get(
    local.address,
    server.port,
    '/',
  )).close();
  await response.first;
  client.close(force: true);
  assert(await over.moveNext() && over.current == '/');

  // Only a part of the request comes.
  final socket = await Socket.connect(local, server.port);
  socket.write('POST /part HTTP/1.1\r\nHost: a\r\nContent-Length: 2\r\n\r\na');
  await socket.close();
  assert(await over.moveNext() && over.current == '/part');
  socket.destroy();

  final forced = HttpClient()..findProxy = null;
  final answer = (await forced.get(
    local.address,
    server.port,
    '/forced',
  )).close();
  answer.ignore();
  while (server.connectionsInfo().active == 0) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  await server.close(force: true);
  assert(await over.moveNext() && over.current == '/forced');
  await expectError<HttpException>(answer);
  forced.close();
  await over.cancel();
}

/// The first write sends the head, without the end of the message or a flush.
Future<void> beginnings() async {
  final isRead = Completer<void>();
  final isAsked = Completer<void>();
  final server = await serve((request) async {
    isAsked.complete();
    assert(await textOf(request) == 'request');
    request.response.write('response');
    await isRead.future;
    await request.response.close();
  });
  final client = HttpClient()..findProxy = null;
  final request = await client.post(local.address, server.port, '/');
  request.write('request');
  await isAsked.future;
  final response = await request.close();
  isRead.complete();
  assert(await textOf(response) == 'response');
  client.close();
  await server.close();
}
