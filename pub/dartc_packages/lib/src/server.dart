import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dartc_digest/dartc_digest.dart';

import 'http.dart';
import 'pubspec.dart';
import 'tar.dart';

/// A version of a package on a server.
typedef Release = ({
  String version,
  String? url,
  String? digest,
  bool isRetracted,

  /// What its `pubspec.yaml` says, as far as others have to know.
  Map<String, Object?> pubspec,
});

/// Whether isolates can ask. A library starts none and waits for one answer at a
/// time.
const _hasOthers = bool.fromEnvironment('dartc.isolates', defaultValue: true);

/// Asks servers of packages, and keeps the packages that it gets.
/// [Protocol](https://github.com/dart-lang/pub/blob/master/doc/repository-spec-v2.md)
final class Servers(
  /// The directory of the user for packages, which this shares with `pub`.
  final String cache,
) {
  /// So many are asked at once, each time in an isolate, as they wait.
  static const _most = 8;

  /// The isolates that have started, each with where it answers.
  final _workers = <SendPort, ReceivePort>{};
  final _idle = <SendPort>[];
  var _started = 0, _isClosed = false;
  final _waiting = Queue<(_Question, Completer<Object?>)>();

  /// Ends the isolates. One that is busy or starts ends when it tells so.
  void close() {
    _isClosed = true;
    _idle.forEach(_end);
    if (!_hasOthers) _client.close();
  }

  void _end(SendPort worker) {
    worker.send(null);
    _workers.remove(worker)!.close();
  }

  /// The versions of [name] at [url], in no order.
  Future<List<Release>> releasesOf(String name, String url) async =>
      (await _ask(_Question(url, name)))! as List<Release>;

  /// Where [version] of the package [name] from [url] is.
  String placeOf(String name, String version, String url) =>
      '$cache/hosted/${_directoryOf(url)}/$name-$version';

  /// The digest of the archive of a package that is in the cache.
  String? digestOf(String name, String version, String url) {
    if (!Directory(placeOf(name, version, url)).existsSync()) return null;
    try {
      return File(_digestFile(cache, name, version, url))
          .readAsStringSync()
          .trim();
    } on FileSystemException {
      return null;
    }
  }

  /// Puts [version] of [name] where [placeOf] says and gives the digest of its
  /// archive, which has to be [digest] unless that is null.
  Future<String> fetch(
    String name,
    String version,
    String url, {
    required String? digest,
    String? from,
  }) async {
    final known = digestOf(name, version, url);
    if (known != null && (digest == null || digest == known)) return known;
    return (await _ask(
          _Question(
            url,
            name,
            version: version,
            from: from,
            digest: digest,
            cache: cache,
          ),
        ))!
        as String;
  }

  /// What asks without isolates. It holds one connection to a server, so the next
  /// question waits for the answer [_before] it.
  late final _client = Client(Platform.environment);
  Future<void> _before = Future.value();

  Future<Object?> _ask(_Question question) {
    if (!_hasOthers) return _askHere(question);
    final answer = Completer<Object?>();
    _waiting.add((question, answer));
    if (_idle.isNotEmpty) {
      _next(_idle.removeLast());
    } else if (_started < _most) {
      _start();
    }
    return answer.future;
  }

  Future<Object?> _askHere(_Question question) async {
    final before = _before, answered = Completer<void>();
    _before = answered.future;
    await before;
    try {
      if (_isClosed) throw PackageFailure('Nobody waits for this.');
      return await _resultOf(_client, question);
    } on Object catch (failure) {
      throw PackageFailure('$failure');
    } finally {
      // Another question can have failed in the meantime.
      if (_isClosed) _client.close();
      answered.complete();
    }
  }

  final _asked = <SendPort, Completer<Object?>>{};

  void _next(SendPort worker) {
    if (_isClosed) return _end(worker);
    if (_waiting.isEmpty) return _idle.add(worker);
    final (question, answer) = _waiting.removeFirst();
    _asked[worker] = answer;
    worker.send(question);
  }

  void _start() {
    final port = ReceivePort();
    _started++;
    late SendPort worker;
    port.listen((message) {
      switch (message) {
        case final SendPort own:
          _workers[worker = own] = port;
        case (_, final String failure):
          _asked.remove(worker)!.completeError(PackageFailure(failure));
        case (final Object? result, null):
          _asked.remove(worker)!.complete(result);
      }
      _next(worker);
    });
    unawaited(Isolate.spawn(_answer, port.sendPort));
  }
}

/// Asks for the versions of [name] at [url], or to put one into [cache].
final class _Question(
  final String url,
  final String name, {
  final String? version,

  /// Where its archive is, if the server told, and what its digest has to be.
  final String? from,
  final String? digest,
  final String cache = '',
});

Future<void> _answer(SendPort home) async {
  final port = ReceivePort(), client = Client(Platform.environment);
  home.send(port.sendPort);
  await for (final question in port) {
    if (question == null) break;
    try {
      home.send((await _resultOf(client, question as _Question), null));
    } on Object catch (failure) {
      // Who asked waits for an answer, whatever goes wrong.
      home.send((null, '$failure'));
    }
  }
  port.close();
  client.close();
}

Future<Object?> _resultOf(Client client, _Question question) =>
    switch (question.version) {
      null => _releases(client, question),
      final version => _fetch(client, question, version),
    };

Future<List<Release>> _releases(Client client, _Question question) async {
  final _Question(:url, :name) = question;
  final bytes = await _get(
    client,
    Uri.parse('$url/api/packages/$name'),
    accept: 'application/vnd.pub.v2+json',
  );
  // Another version of what needs it may do without it.
  if (bytes == null) return const [];
  try {
    final {'versions': versions as List<Object?>} =
        jsonDecode(utf8.decode(bytes)) as Map<String, Object?>;
    return [
      for (final entry in versions)
        if (entry case {
          'version': final String version,
          'pubspec': final Map<String, Object?> pubspec,
        })
          (
            version: version,
            url: entry['archive_url'] as String?,
            digest: entry['archive_sha256'] as String?,
            isRetracted: entry['retracted'] == true,
            pubspec: {
              for (final key in const [
                'name',
                'version',
                'environment',
                'dependencies',
              ])
                key: pubspec[key],
            },
          ),
    ];
  } on Object catch (failure) {
    if (failure is! FormatException && failure is! TypeError) rethrow;
    throw PackageFailure('$url tells of $name in an unknown format.');
  }
}

Future<String> _fetch(Client client, _Question question, String version) async {
  final _Question(:url, :name, :cache) = question;
  var from = question.from, expected = question.digest;
  // Only pub.dev is known to have the archives of all versions there.
  if (from == null && expected != null && url == Hosted.usual) {
    from = '$url/api/archives/$name-$version.tar.gz';
  }
  if (from == null) {
    final release = (await _releases(
      client,
      question,
    )).where((release) => release.version == version).firstOrNull;
    from = release?.url;
    expected ??= release?.digest;
  }
  final archive = from == null
      ? null
      : await _get(client, Uri.parse('$url/').resolve(from));
  if (archive == null) throw PackageFailure('$url has no $name $version.');
  final digest = hexOf(sha256(archive));
  if (expected != null && digest != expected) {
    throw PackageFailure(
      'The archive of $name $version from $url is not the expected one:\n'
      'its SHA-256 digest is $digest, not $expected.',
    );
  }
  final place = '$cache/hosted/${_directoryOf(url)}/$name-$version';
  final known = File(_digestFile(cache, name, version, url));
  // Where this ends early, no digest may vouch for what is there.
  if (known.existsSync()) known.deleteSync();
  final bool isOurs;
  try {
    isOurs = put(
      place,
      (made) => unpackTar(gzip.decode(archive) as Uint8List, made),
    );
  } on FormatException catch (failure) {
    throw PackageFailure('$name $version: ${failure.message}.');
  }
  // Another process tells the digest of what it put.
  if (isOurs) {
    known
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(digest);
  }
  return digest;
}

/// Lets [make] fill a directory beside [place] and moves it there, so that what
/// is there is whole. It replaces what was there, but not what another process
/// puts there meanwhile, and tells whether it did.
bool put(String place, void Function(String directory) make) {
  final target = Directory(place);
  final parent = target.parent..createSync(recursive: true);
  final made = parent.createTempSync('dartc-');
  final isOld = target.existsSync();
  try {
    make(made.path);
    if (isOld) target.deleteSync(recursive: true);
    try {
      made.renameSync(place);
      return true;
    } on FileSystemException {
      // Another process was faster, and may read there what it put.
      if (isOld || !target.existsSync()) rethrow;
      made.deleteSync(recursive: true);
      return false;
    }
  } on Object {
    if (made.existsSync()) made.deleteSync(recursive: true);
    rethrow;
  }
}

/// What is at [uri], or null if nothing is.
Future<Uint8List?> _get(Client client, Uri uri, {String accept = '*/*'}) async {
  for (var tries = 1; ; tries++) {
    final last = tries == 6;
    try {
      final answer = await client.get(uri, accept: accept);
      switch (answer.status) {
        case 200:
          return answer.body;
        case 404:
          return null;
        case 401 || 403:
          throw PackageFailure(
            '$uri wants to know who asks: ${answer.status}.',
          );
        case final status when last || status < 500 && status != 429:
          throw PackageFailure('$uri answers with $status.');
      }
    } on SocketException catch (failure) {
      if (last) throw PackageFailure('$uri: ${failure.message}.');
    } on HttpException catch (failure) {
      if (last) throw PackageFailure('$uri: ${failure.message}.');
    }
    await Future<void>.delayed(Duration(milliseconds: 100 << tries));
  }
}

String _digestFile(String cache, String name, String version, String url) =>
    '$cache/hosted-hashes/${_directoryOf(url)}/$name-$version.sha256';

/// The directory of the cache for the server at [url], as `pub` names it.
String _directoryOf(String url) => url
    .replaceFirst(
      RegExp(r'^(https://|http://(?=localhost|127\.0\.0\.1|\[::1\]))'),
      '',
    )
    .replaceAllMapped(
      RegExp(r'[<>:"\\/|?*%]'),
      (match) => '%${match[0]!.codeUnitAt(0)}',
    );
