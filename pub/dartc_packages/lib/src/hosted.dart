import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc_digest/dartc_digest.dart';

import 'http.dart';
import 'tar.dart';

/// What keeps a package from being fetched.
final class FetchFailure(final String message) implements Exception {
  @override
  String toString() => message;
}

/// A server of packages.
/// [Protocol](https://github.com/dart-lang/pub/blob/master/doc/repository-spec-v2.md)
final class Hosted(final Uri server) {
  final _client = Client(Platform.environment);

  void close() => _client.close();

  /// Where `pub` keeps the packages of a user, which this shares.
  static String cacheOf(Map<String, String> environment) =>
      environment['PUB_CACHE'] ??
      (Platform.isWindows
          ? '${environment['LOCALAPPDATA']}/Pub/Cache'
          : '${environment['HOME']}/.pub-cache');

  /// Fetches [version] of the package [name], or its latest one, into [cache]
  /// if it is not there. Gives its directory.
  Future<String> fetch(String name, String? version, String cache) async {
    final Object? listing;
    try {
      listing = jsonDecode(
        utf8.decode(
          await _get(
            server.resolve('/api/packages/$name'),
            'application/vnd.pub.v2+json',
          ),
        ),
      );
    } on FormatException {
      throw FetchFailure('$server tells of $name in an unknown format.');
    }
    final Map<String, Object?> found;
    if (listing case {
      'latest': final Map<String, Object?> latest,
      'versions': final List<Object?> versions,
    }) {
      found = version == null
          ? latest
          : versions
                    .cast<Map<String, Object?>>()
                    .where((entry) => entry['version'] == version)
                    .firstOrNull ??
                (throw FetchFailure('$name has no version $version.'));
    } else {
      throw FetchFailure('$server tells of $name in an unknown format.');
    }
    if (found case {
      'version': final String version,
      'archive_url': final String url,
      'archive_sha256': final String digest,
    }) {
      final place = '$cache/hosted/${server.host}/$name-$version';
      if (Directory(place).existsSync()) return place;
      final archive = await _get(server.resolve(url), null);
      if (hexOf(sha256(archive)) != digest) {
        throw FetchFailure('The archive of $name $version is not what it was.');
      }
      _place(archive, place);
      return place;
    }
    throw FetchFailure('$server tells no digest of $name.');
  }

  /// Unpacks [archive] beside [place] first, so that what is there is whole.
  void _place(Uint8List archive, String place) {
    final parent = Directory(place).parent..createSync(recursive: true);
    final made = parent.createTempSync('dartc-');
    try {
      unpackTar(gzip.decode(archive) as Uint8List, made.path);
      made.renameSync(place);
    } on Object {
      made.deleteSync(recursive: true);
      // Another process may have been faster.
      if (!Directory(place).existsSync()) rethrow;
    }
  }

  Future<Uint8List> _get(Uri uri, String? accept) async {
    for (var tries = 1; ; tries++) {
      try {
        return await _client.get(uri, accept: accept ?? '*/*');
      } on SocketException {
        if (tries == 3) rethrow;
      }
      await Future<void>.delayed(Duration(milliseconds: 200 << tries));
    }
  }
}
