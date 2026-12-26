import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartc_libraries/digests.dart';

/// Digest authentication, by [RFC 7616](https://www.rfc-editor.org/rfc/rfc7616).
Future<void> main() async {
  // Unless all is done.
  exitCode = 1;
  await counts();
  await unknown();
  exitCode = 0;
}

final local = InternetAddress.loopbackIPv4;

Future<HttpServer> serve(FutureOr<void> Function(HttpRequest) answer) async =>
    (await HttpServer.bind(local, 0))..listen(answer);

/// [RFC 7616, 3.4](https://www.rfc-editor.org/rfc/rfc7616#section-3.4)
Future<void> counts() async {
  String hash(String text) => [
    for (final byte in md5(utf8.encode(text)))
      byte.toRadixString(16).padLeft(2, '0'),
  ].join();
  final arrival = Completer<void>();
  final release = Completer<void>();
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
      if (request.uri.path == '/p/late') {
        arrival.complete();
        await release.future;
      }
      if (request.uri.query case final next when next.isNotEmpty) {
        request.response.headers.set(
          'authentication-info',
          'qop=auth, nextnonce="$next"',
        );
      }
      request.response.write('${parameters['nonce']} ${parameters['nc']}');
    }
    await request.response.close();
  });
  final client = HttpClient()..findProxy = null;
  void add() => client.addCredentials(
    Uri(scheme: 'http', host: local.address, port: server.port, path: '/p'),
    'a, b',
    HttpClientDigestCredentials('me', 'open'),
  );
  Future<String> count(String path) async {
    final request = await client.get(local.address, server.port, path);
    return utf8.decodeStream(await request.close());
  }

  // The server refuses both of the first ones with the same nonce, and each of
  // them gets the credentials.
  client.authenticate = (url, _, _) async {
    if (url.path.startsWith('/p')) add();
    return url.path.startsWith('/p');
  };
  final both = await Future.wait([count('/p/1'), count('/p/2')]);
  assert(both.toSet().containsAll(['n 00000001', 'n 00000002']));
  // The nonce that a late response names was in use since.
  final last = count('/p/late?m');
  await arrival.future;
  assert(await count('/p?m') == 'n 00000004');
  assert(await count('/p?k') == 'm 00000001');
  release.complete();
  assert(await last == 'n 00000003');
  assert(await count('/p') == 'k 00000001');
  final other = await client.get(local.address, server.port, '/');
  assert((await other.close()).statusCode == 401);
  client.close();
  await server.close();
}

/// What the client cannot answer is as if it was not there, and no request is
/// repeated for it. A server names what it likes best first.
Future<void> unknown() async {
  for (final other in ['algorithm=SHA-256', 'qop="auth-int"']) {
    for (final isKnown in [false, true]) {
      var requests = 0;
      final server = await serve((request) {
        requests++;
        final response = request.response;
        if (request.headers.value('authorization') == null) {
          response.statusCode = 401;
          response.headers.noFolding('www-authenticate');
          response.headers.set('www-authenticate', [
            'Digest realm="", nonce="n", $other',
            if (isKnown) 'Digest realm="", nonce="n", algorithm=MD5',
          ]);
        }
        response.close();
      });
      final url = Uri.parse('http://127.0.0.1:${server.port}/');
      final client = HttpClient()
        ..findProxy = null
        ..addCredentials(url, '', HttpClientDigestCredentials('me', 'open'))
        ..authenticate = (_, _, _) async => true;
      final response = await (await client.getUrl(url)).close();
      assert(response.statusCode == (isKnown ? 200 : 401));
      assert(requests == (isKnown ? 2 : 1));
      client.close();
      await server.close();
    }
  }
}
