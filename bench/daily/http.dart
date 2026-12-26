import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:http/http.dart' as http;

final class _Get() extends Command<int> {
  this {
    argParser
      ..addOption('times', abbr: 'n', defaultsTo: '1500')
      ..addMultiOption('header', abbr: 'H')
      ..addFlag('verbose', abbr: 'v');
  }

  @override
  String get name => 'get';
  @override
  String get description => 'Gets a page of a server of its own.';

  @override
  Future<int> run() async {
    final options = argResults!;
    final server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((request) async {
      final body = await utf8.decodeStream(request);
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'path': request.uri.path,
          'query': request.uri.queryParameters,
          'body': body,
          'kind': request.headers.value('x-kind'),
        }),
      );
      await request.response.close();
    });
    final client = http.Client();
    final headers = {
      for (final header in options['header'] as List<String>)
        header.split(':').first: header.split(':').last.trim(),
    };
    var sum = 0;
    for (var i = 0; i < int.parse(options['times'] as String); i++) {
      final uri = Uri.http('127.0.0.1:${server.port}', '/item/$i', {
        'q': '$i é',
      });
      final got = await client.get(uri, headers: headers);
      final put = await client.post(uri, headers: headers, body: {'a': '$i'});
      sum += (jsonDecode(got.body) as Map)['path'].toString().length;
      sum += (jsonDecode(put.body) as Map)['body'].toString().length;
      if (i == 3) print('${got.statusCode} ${got.body}\n${put.body}');
    }
    final form = http.MultipartRequest(
      'POST',
      Uri.http('127.0.0.1:${server.port}', '/f'),
    )..fields['name'] = 'value';
    print((await client.send(form)).statusCode);
    print(sum);
    client.close();
    await server.close();
    return 0;
  }
}

Future<void> main(List<String> arguments) async {
  final runner = CommandRunner<int>('tool', 'Talks to servers.')
    ..addCommand(_Get());
  runner.argParser.addFlag('version');
  if (arguments.isEmpty) {
    print(runner.usage);
    print(runner.commands['get']!.usage);
    try {
      await runner.run(['gte']);
    } on UsageException catch (e) {
      print(e);
    }
    arguments = ['get', '-H', 'x-kind: plain', '-v'];
  }
  exitCode = await runner.run(arguments) ?? 0;
}
