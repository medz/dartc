import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc_digest/dartc_digest.dart';

/// A server of packages on this machine.
final class PackageServer._(final HttpServer _server) {
  static Future<PackageServer> start() async {
    final server = PackageServer._(await HttpServer.bind('localhost', 0));
    server._server.listen(server._answer);
    return server;
  }

  final _releases = <String, List<Map<String, Object?>>>{};
  final _archives = <String, Uint8List>{};

  /// The paths that were asked for.
  final asked = <String>[];

  /// Answers for one of these packages wait for what it has.
  final held = <String, Future<void>>{};

  /// How many requests to refuse before the next answer.
  var refusals = 0;

  String get url => 'http://localhost:${_server.port}';

  Future<void> close() => _server.close(force: true);

  /// Offers a version with [dependencies] from this server, or as they say.
  void add(
    String name,
    String version, {
    Map<String, Object> dependencies = const {},
    String sdk = '^3.0.0',
    bool isRetracted = false,
    Uint8List? archive,
    String? digest,
  }) {
    final pubspec = {
      'name': name,
      'version': version,
      'environment': {'sdk': sdk},
      'dependencies': {
        for (final MapEntry(:key, :value) in dependencies.entries)
          key: value is Map ? value : {'hosted': url, 'version': value},
      },
    };
    final bytes =
        archive ??
        archiveOf({
          'pubspec.yaml': jsonEncode(pubspec),
          'bin/$name.sh': '#!/bin/sh\n',
          'lib/$name.dart': 'const version = "$version";\n',
        });
    final path = '/files/$name-$version.tar.gz';
    _archives[path] = bytes;
    (_releases[name] ??= []).add({
      'version': version,
      'pubspec': pubspec,
      'archive_url': '$url$path',
      'archive_sha256': digest ?? hexOf(sha256(bytes)),
      if (isRetracted) 'retracted': true,
    });
  }

  Future<void> _answer(HttpRequest request) async {
    final path = request.uri.path, response = request.response;
    asked.add(path);
    await held[path.split('/').last];
    if (refusals > 0) {
      refusals--;
      response.statusCode = 503;
    } else if (_archives[path] case final bytes?) {
      response
        ..contentLength = bytes.length
        ..add(bytes);
    } else if (_releases[path.split('/').last] case final releases?) {
      response.write(jsonEncode({'versions': releases}));
    } else {
      response.statusCode = 404;
    }
    await response.close();
  }
}

/// An archive with [files], as `tar` and `gzip` make it. With [type], the last
/// one is of another kind. Those below `bin/` can be run.
Uint8List archiveOf(Map<String, String> files, {String type = '0'}) {
  final tar = BytesBuilder();
  for (final (i, MapEntry(key: name, value: text)) in files.entries.indexed) {
    final content = utf8.encode(text), header = Uint8List(512);
    void put(int at, String text) => header.setAll(at, ascii.encode(text));
    put(0, name);
    put(100, name.startsWith('bin/') ? '0000755' : '0000644');
    put(124, content.length.toRadixString(8).padLeft(11, '0'));
    put(148, '        ');
    put(156, i == files.length - 1 ? type : '0');
    put(257, 'ustar');
    put(263, '00');
    final sum = header.reduce((a, b) => a + b);
    put(148, '${sum.toRadixString(8).padLeft(6, '0')}\x00');
    tar
      ..add(header)
      ..add(content)
      ..add(Uint8List(-content.length & 511));
  }
  tar.add(Uint8List(1024));
  return gzip.encode(tar.takeBytes()) as Uint8List;
}
