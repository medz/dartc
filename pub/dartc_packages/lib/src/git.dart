import 'dart:convert';
import 'dart:io';

import 'package:dartc_digest/dartc_digest.dart';

import 'pubspec.dart';
import 'server.dart';

/// The commit that a repository has under a name, in a directory of its own.
typedef Checkout = ({String commit, String directory});

/// Gets repositories with the `git` of the user, into [_cache]. Paths to them
/// start at [_root].
final class Repositories(final String _cache, final String _root) {
  final _fetched = <String, Future<String>>{};

  /// The commit that [source] names, or [commit] if that is given.
  Future<Checkout> checkOut(Git source, {String? commit}) async {
    final ref = source.ref;
    final url = Git.isRelative(source.url)
        ? joined(_root, source.url)
        : source.url;
    final name = url.split(RegExp(r'[/\\:]')).lastWhere((part) => part != '');
    final stem = name.endsWith('.git')
        ? name.substring(0, name.length - 4)
        : name;
    String placeOf(String commit) => '$_cache/git/$stem-$commit';
    if (commit != null && Directory(placeOf(commit)).existsSync()) {
      return (commit: commit, directory: placeOf(commit));
    }
    final copy = await (_fetched[url] ??= _fetch(url, stem));
    final found =
        commit ?? await _run(['-C', copy, 'rev-parse', '$ref^{commit}']);
    final place = placeOf(found);
    if (!Directory(place).existsSync()) {
      await _clone('$_cache/git', copy, place, (made) async {
        await _run(['-C', made, 'checkout', '--quiet', '--detach', found]);
      }, options: ['--no-checkout']);
    }
    return (commit: found, directory: place);
  }

  /// Copies all commits at [url], or those that are new since the last time.
  Future<String> _fetch(String url, String stem) async {
    final digest = hexOf(sha256(utf8.encode(url)));
    final copy = '$_cache/git/cache/$stem-$digest';
    if (Directory(copy).existsSync()) {
      await _run(['-C', copy, 'fetch', '--quiet', '--prune']);
      return copy;
    }
    await _clone(
      '$_cache/git/cache',
      url,
      copy,
      (_) async {},
      options: ['--mirror'],
    );
    return copy;
  }

  /// Clones [from] to a directory in [parent], lets [finish] work on it, and
  /// moves it to [place].
  Future<void> _clone(
    String parent,
    String from,
    String place,
    Future<void> Function(String made) finish, {
    required List<String> options,
  }) async {
    final made = (Directory(
      parent,
    )..createSync(recursive: true)).createTempSync('dartc-');
    try {
      await _run(['clone', '--quiet', ...options, '--', from, made.path]);
      await finish(made.path);
      put(place, (empty) {
        Directory(empty).deleteSync();
        made.renameSync(empty);
      });
    } finally {
      if (made.existsSync()) made.deleteSync(recursive: true);
    }
  }

  /// Puts the files that [ref] names at [url] into [directory], without what
  /// came before them, and gives the commit.
  static Future<String> copy(String url, String ref, String directory) async {
    var last = '';
    for (final command in [
      ['init', '--quiet'],
      ['fetch', '--quiet', '--depth=1', '--', url, ref],
      ['checkout', '--quiet', 'FETCH_HEAD'],
      ['rev-parse', '--short', 'HEAD'],
    ]) {
      last = await _run(['-C', directory, ...command]);
    }
    return last;
  }

  static Future<String> _run(List<String> arguments) async {
    final ProcessResult result;
    try {
      result = await Process.run('git', arguments);
    } on ProcessException {
      throw PackageFailure(
        'What is in a repository needs git, which is not here.',
      );
    }
    if (result.exitCode != 0) {
      throw PackageFailure(
        'git ${arguments.join(' ')} failed:\n${'${result.stderr}'.trim()}',
      );
    }
    return (result.stdout as String).trim();
  }
}
