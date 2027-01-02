import 'dart:io';
import 'dart:math';

import 'package:dartc_digest/dartc_digest.dart';
import 'package:dartc_sources/dartc_sources.dart' show Cache;

import 'files.dart';

/// A directory for what the builds of a program have, which only one process
/// uses at a time. That takes it from where the last one left it, so nobody
/// else can change what is there or read half of it.
final class StatePlace._(
  final Directory _directory,

  /// Where a later process looks for it, if anywhere.
  final String? _home, {

  /// Whether an earlier process left all that it had.
  required final bool isKept,
}) {
  /// The place for the builds of what [words] tell.
  factory take(List<Object?> words) {
    final cache = Cache.of(Platform.environment)?.directory;
    final self = File(Platform.resolvedExecutable);
    if (cache == null || !self.existsSync()) return _passing;
    try {
      // Another build of the same source has its objects in another way.
      final name = Fingerprint()..add(self.readAsBytesSync());
      for (final word in words) {
        name.text('$word');
      }
      final all = Directory('${cache.path}/programs')..createSync();
      _drop(all);
      final home = '${all.path}/${hexOf(name.close())}';
      final own = '$home.${Random().nextInt(1 << 32)}';
      try {
        return StatePlace._(
          Directory(home).renameSync(own),
          home,
          isKept: true,
        );
      } on FileSystemException {
        return StatePlace._(Directory(own)..createSync(), home, isKept: false);
      }
    } on FileSystemException {
      return _passing;
    }
  }

  static StatePlace get _passing => StatePlace._(
    Directory.systemTemp.createTempSync('dartc-state-'),
    null,
    isKept: false,
  );

  String get path => _directory.path;

  /// Leaves it to a later process if it [isKept], or else deletes it.
  Future<void> leave({required bool isKept}) async {
    if (_home case final home? when isKept) {
      try {
        final old = Directory(home);
        if (old.existsSync()) old.deleteSync(recursive: true);
        File('$path/state').setLastModifiedSync(DateTime.now());
        _directory.renameSync(home);
        return;
      } on FileSystemException {
        // Another process was faster.
      }
    }
    await deleteSoon(_directory);
  }

  /// How many programs stay, and how long one does that nobody left, as its
  /// process may still run.
  static const _most = 4, _longest = Duration(days: 30);

  static void _drop(Directory all) {
    final left = <(DateTime, Directory)>[], now = DateTime.now();
    for (final entry in all.listSync(followLinks: false)) {
      if (entry is! Directory) continue;
      final changed = File('${entry.path}/state').statSync().modified;
      if (!entry.uri.pathSegments.reversed.skip(1).first.contains('.')) {
        left.add((changed, entry));
      } else if (now.difference(entry.statSync().modified) > _longest) {
        entry.deleteSync(recursive: true);
      }
    }
    left.sort((a, b) => b.$1.compareTo(a.$1));
    for (final (_, entry) in left.skip(_most)) {
      entry.deleteSync(recursive: true);
    }
  }
}
