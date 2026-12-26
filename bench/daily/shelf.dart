import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as io;
import 'package:shelf_router/shelf_router.dart';

final _notes = <int, Map<String, Object?>>{};

Response _json(Object? value, {int status = 200}) => Response(
  status,
  body: jsonEncode(value),
  headers: {'content-type': 'application/json'},
);

Middleware get _timing =>
    (inner) => (request) async {
      final response = await inner(request);
      return response.change(headers: {'x-path': '/${request.url.path}'});
    };

Future<void> main(List<String> arguments) async {
  final router = Router()
    ..get('/', (Request _) => Response.ok('hello\n'))
    ..get('/notes', (Request _) => _json(_notes.values.toList()))
    ..get('/notes/<id|[0-9]+>', (Request _, String id) {
      final note = _notes[int.parse(id)];
      return note == null ? _json({'error': 'none'}, status: 404) : _json(note);
    })
    ..post('/notes', (Request request) async {
      final body = jsonDecode(await request.readAsString()) as Map;
      final id = _notes.length + 1;
      _notes[id] = {'id': id, 'title': body['title'], 'tags': body['tags']};
      return _json(_notes[id], status: 201);
    })
    ..delete('/notes/<id>', (Request _, String id) {
      _notes.remove(int.parse(id));
      return Response(204);
    });
  final handler = const Pipeline()
      .addMiddleware(_timing)
      .addMiddleware(createMiddleware(errorHandler: (e, _) => _json('$e')))
      .addHandler(router.call);
  final server = await io.serve(handler, '127.0.0.1', 0);
  final client = HttpClient();
  final rounds = arguments.isEmpty ? 2000 : int.parse(arguments.first);
  Future<String> send(String method, String path, [Object? body]) async {
    final request = await client.open(method, '127.0.0.1', server.port, path);
    if (body != null) request.write(jsonEncode(body));
    final response = await request.close();
    final text = await utf8.decodeStream(response);
    return '${response.statusCode} ${response.headers.value('x-path')} $text';
  }

  var length = 0;
  for (var i = 0; i < rounds; i++) {
    length += (await send('POST', '/notes', {
      'title': 'note $i',
      'tags': ['a', 'b$i'],
    })).length;
    length += (await send('GET', '/notes/${i + 1}')).length;
  }
  print(await send('GET', '/'));
  print(await send('GET', '/notes/7'));
  print(await send('GET', '/notes/999999'));
  print(await send('DELETE', '/notes/7'));
  print(await send('GET', '/nowhere'));
  print((await send('GET', '/notes')).length);
  print(length);
  client.close();
  await server.close();
}
