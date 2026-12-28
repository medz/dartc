import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:dartc_packages/src/http.dart';
import 'package:test/test.dart';

void main() {
  test('a proxy gets the whole address of what is not secure', () async {
    final server = await ServerSocket.bind('localhost', 0);
    final heads = <String>[];
    server.listen((socket) async {
      final head = StringBuffer();
      await for (final bytes in socket) {
        head.write(ascii.decode(bytes));
        if ('$head'.endsWith('\r\n\r\n')) break;
      }
      heads.add('$head');
      socket.write('HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok');
      await socket.close();
    });
    final proxy = 'http://me:secret@localhost:${server.port}';
    // It blocks its isolate while it waits.
    final body = await Isolate.run(() async {
      final client = Client({'http_proxy': proxy});
      final uri = Uri.parse('http://packages.example:81/a?b=c');
      final answer = await client.get(uri, accept: '*/*');
      client.close();
      return ascii.decode(answer.body);
    });
    await server.close();
    expect(body, 'ok');
    expect(const LineSplitter().convert(heads.single), [
      'GET http://packages.example:81/a?b=c HTTP/1.1',
      'Host: packages.example:81',
      'User-Agent: dartc',
      'Accept: */*',
      'Proxy-Authorization: Basic ${base64.encode(ascii.encode('me:secret'))}',
      '',
    ]);
  });
}
