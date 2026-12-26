import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tls/io.dart';
import 'package:tls/src/certificate.dart';
import 'package:tls/src/record.dart';

import 'support/records.dart';
import 'support/server.dart';

final _roots = TlsRoots([Certificate(serverCertificate)]);

/// A server at a port of this computer.
final class _Host(final ServerSocket _listener, final Server server) {
  late final Socket socket;
  late final StreamSubscription<Uint8List> input;
  final isGone = Completer<void>();

  static Future<_Host> start(Server server) async {
    final host = _Host(await ServerSocket.bind('127.0.0.1', 0), server);
    unawaited(host._accept());
    return host;
  }

  Future<void> _accept() async {
    socket = await _listener.first;
    input = socket.listen(
      (bytes) {
        final answer = server.take(bytes);
        if (answer.isNotEmpty) socket.add(answer);
      },
      onError: (_) {},
      onDone: isGone.complete,
    );
  }

  int get port => _listener.port;

  void say(int type, List<int> content) =>
      socket.add(server.send(type, content));

  void stop() => socket.destroy();
}

/// A client and its server. The certificate is for a name that no host here
/// has.
Future<(TlsSocket, _Host)> _pair(Server server) async {
  final host = await _Host.start(server);
  final socket = await Socket.connect('127.0.0.1', host.port);
  final secured = await TlsSocket.secure(
    socket,
    host: 'server.test',
    roots: _roots,
  );
  addTearDown(() {
    secured.destroy();
    host.stop();
  });
  return (secured, host);
}

void main() {
  for (final (name, make) in [
    ('TLS 1.3', NewServer.new),
    ('TLS 1.2', OldServer.new),
  ]) {
    group(name, () {
      _ends(make);
      _waits(make);
    });
  }
  test('One side may end before the other in TLS 1.3', _half);
  group('A server', _refusal);
  test('An answer of HTTP is whole if its length is', _cutAnswer);
}

void _ends(Server Function() make) {
  test('carries texts', () async {
    final (client, host) = await _pair(make());
    final heard = client.map(utf8.decode).take(2).toList();
    client.write('question');
    await client.flush();
    host
      ..say(ContentType.applicationData, utf8.encode('first'))
      ..say(ContentType.applicationData, utf8.encode('second'));
    expect(await heard, ['first', 'second']);
    // The other side may not have read the question yet.
    await client.close();
    await host.isGone.future;
    expect(host.server.heard, contains(equals(utf8.encode('question'))));
  });

  test('ends in peace', () async {
    final (client, host) = await _pair(make());
    host
      ..say(ContentType.applicationData, [1])
      ..say(ContentType.alert, [1, 0]);
    expect(await client.toList(), [
      [1],
    ]);
    await client.close();
    await host.isGone.future;
    expect(host.server.heard.last, 'alert 0');
  });

  test('tells that somebody cut it', () async {
    final (client, host) = await _pair(make());
    host.say(ContentType.applicationData, [1]);
    await host.socket.flush();
    unawaited(host.socket.close());
    await expectLater(
      client,
      emitsInOrder([
        [1],
        emitsError(isA<TlsFailure>()),
        emitsDone,
      ]),
    );
    client.write('more');
    await expectLater(client.flush(), throwsAlert(.closeNotify));
  });
}

void _waits(Server Function() make) {
  test('waits for whoever reads', () async {
    final (client, host) = await _pair(make());
    final heard = <int>[];
    final subscription = client.listen((text) => heard.addAll(text))..pause();
    host.say(ContentType.applicationData, [1, 2]);
    await host.socket.flush();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(heard, isEmpty);
    subscription.resume();
    host.say(ContentType.alert, [1, 0]);
    await subscription.asFuture<void>();
    expect(heard, [1, 2]);
  });

  test('still takes texts after nobody reads any more', () async {
    final (client, host) = await _pair(make());
    final heard = client.take(1).toList();
    // They arrive at once.
    host.socket.add([
      for (final text in [1, 2, 3])
        ...host.server.send(ContentType.applicationData, [text]),
    ]);
    expect(await heard, [
      [1],
    ]);
    client.add([4]);
    await client.close();
    await host.isGone.future;
    expect(
      host.server.heard,
      containsAllInOrder([
        equals([4]),
        'alert 0',
      ]),
    );
  });

  for (final length in [1, 100000000]) {
    test('lets go of a source after $length bytes', () async {
      final (client, host) = await _pair(make());
      host.input.pause();
      final isLetGo = Completer<void>();
      final source = StreamController<List<int>>(onCancel: isLetGo.complete);
      client.add([0]);
      final sent = expectLater(
        client.addStream(source.stream),
        throwsA(isA<SocketException>()),
      );
      source.add(Uint8List(length));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      client.destroy();
      await sent;
      await isLetGo.future;
    });
  }

  test('takes a lot at once', () async {
    final (client, host) = await _pair(make());
    final text = Uint8List.fromList([
      for (var i = 0; i < 3000000; i++) i * i >> 8 & 255,
    ]);
    client.add(text);
    await client.close();
    await host.isGone.future;
    final heard = BytesBuilder();
    host.server.heard.whereType<Uint8List>().forEach(heard.add);
    expect(heard.takeBytes(), text);
  });
}

Future<void> _half() async {
  final (client, host) = await _pair(NewServer());
  final heard = client.toList();
  await client.close();
  await host.isGone.future;
  host
    ..say(ContentType.applicationData, [1])
    ..say(ContentType.alert, [1, 0]);
  expect(await heard, [
    [1],
  ]);
}

void _refusal() {
  test('for another name is refused, unless somebody accepts it', () async {
    final first = await _Host.start(NewServer());
    await expectLater(
      TlsSocket.connect('127.0.0.1', first.port, roots: _roots),
      throwsAlert(.badCertificate),
    );
    await first.isGone.future;
    expect(first.server.heard.last, 'alert 42');

    final second = await _Host.start(NewServer());
    final client = await TlsSocket.connect(
      '127.0.0.1',
      second.port,
      roots: _roots,
      onBadCertificate: (failure, certificates) =>
          failure.alert == .badCertificate &&
          certificates.single.length == serverCertificate.length,
    );
    client.destroy();
    await second.isGone.future;
  });

  test('that says nothing is not waited for', () async {
    final silent = await ServerSocket.bind('127.0.0.1', 0);
    addTearDown(silent.close);
    await expectLater(
      TlsSocket.connect(
        '127.0.0.1',
        silent.port,
        roots: _roots,
        timeout: const Duration(milliseconds: 100),
      ),
      throwsA(isA<SocketException>()),
    );
    final task = await TlsSocket.startConnect(
      '127.0.0.1',
      silent.port,
      roots: _roots,
    );
    final result = expectLater(task.socket, throwsA(isA<SocketException>()));
    task.cancel();
    await result;
  });

  test('may agree on TLS in another protocol first', () async {
    final server = NewServer();
    final listener = await ServerSocket.bind('127.0.0.1', 0);
    addTearDown(listener.close);
    listener.listen((socket) {
      socket.listen((bytes) {
        final isPlain = bytes.length == 1;
        socket.add(isPlain ? [2] : server.take(bytes));
      }, onError: (_) {});
    });
    final socket = await Socket.connect('127.0.0.1', listener.port);
    final answer = Completer<void>();
    final subscription = socket.listen((bytes) => answer.complete());
    socket.add([1]);
    await answer.future;
    subscription.pause();
    final client = await TlsSocket.secure(
      socket,
      host: 'server.test',
      subscription: subscription,
      roots: _roots,
    );
    expect(client.certificates, [serverCertificate]);
    client.destroy();
  });
}

/// Some servers end a connection without a word, as those of Google do.
Future<void> _cutAnswer() async {
  for (final (length, isWhole) in [
    ('Content-Length: 4\r\n', true),
    ('Content-Length: 5\r\n', false),
  ]) {
    final host = await _Host.start(NewServer());
    final client = HttpClient()
      ..connectionFactory = (url, _, _) => TlsSocket.startConnect(
        url.host,
        url.port,
        roots: _roots,
        onBadCertificate: (_, _) => true,
      );
    addTearDown(() => client.close(force: true));
    final request = await client.getUrl(
      Uri.parse('https://127.0.0.1:${host.port}/'),
    );
    final answer = request.close();
    host.say(
      ContentType.applicationData,
      utf8.encode('HTTP/1.1 200 OK\r\nConnection: close\r\n$length\r\ntext'),
    );
    await host.socket.flush();
    host.stop();
    final body = answer.then(utf8.decodeStream);
    await expectLater(
      body,
      isWhole ? completion('text') : throwsA(isA<Exception>()),
      reason: length,
    );
  }
}
