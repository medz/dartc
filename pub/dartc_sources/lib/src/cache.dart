import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dartc_digest/dartc_digest.dart';

/// What a file with [bytes] is called: their digest and how many they are.
String cacheName(Uint8List bytes) => '${hexOf(sha256(bytes))}-${bytes.length}';

/// Files that later compilations of a user read. Its bytes name each, so
/// nothing but what was written is ever read.
///
/// It only saves time, so what the system refuses is left undone.
final class Cache(final String _directory) {
  /// The cache in the [place] that [environment] tells, if there is one.
  static Cache? of(Map<String, String> environment) =>
      switch (place(environment)) {
        final directory? => Cache(directory),
        null => null,
      };

  /// The directory for a cache: `DARTC_CACHE` names it, or none if it is empty.
  /// Else it is where this system keeps such files of a user, if there is one.
  static String? place(Map<String, String> environment) {
    String? below(String variable, String path) =>
        switch (environment[variable]) {
          null || '' => null,
          final directory => '$directory$path',
        };
    return environment.containsKey('DARTC_CACHE')
        ? below('DARTC_CACHE', '')
        : Platform.isWindows
        ? below('LOCALAPPDATA', r'\dartc')
        : Platform.isMacOS
        ? below('HOME', '/Library/Caches/dartc')
        : below('XDG_CACHE_HOME', '/dartc') ?? below('HOME', '/.cache/dartc');
  }

  /// How long a file is kept that no compilation reads.
  static const _kept = Duration(days: 30);

  /// The files of this cache, also one that is not completely written, which
  /// has a number after its name. The user may keep others beside them.
  static final _own = RegExp(r'^[0-9a-f]{64}-[0-9]+(\.[0-9]+)?$');

  /// Whether this cache has dropped what was not read for long. A compilation
  /// can write one file for each package, and to list thousands of files for
  /// each of those takes longer than to compile.
  var _dropped = false;

  static bool _names(String name, int length) => name.endsWith('-$length');

  String _path(String name) => '$_directory${Platform.pathSeparator}$name';

  /// The bytes that are called [name], if they are here.
  Uint8List? read(String name) {
    final file = File(_path(name));
    final Uint8List bytes;
    try {
      if (!_names(name, file.lengthSync())) return null;
      bytes = file.readAsBytesSync();
    } on FileSystemException {
      return null;
    }
    if (cacheName(bytes) != name) return null;
    _attempt(() {
      final now = DateTime.now();
      if (now.difference(file.lastModifiedSync()).inDays > 0) {
        file.setLastModifiedSync(now);
      }
    });
    return bytes;
  }

  /// Keeps [bytes], which are called [name]. A reader finds all of them or
  /// none. The first time, it also drops what was not read for long.
  ///
  /// Only their number is checked: a digest would take most of the time that
  /// writing does, and [read] refuses other bytes.
  void write(String name, Uint8List bytes) => _attempt(() {
    if (!_names(name, bytes.length)) return;
    final directory = _created();
    final staged = File(_path('$name.${Random().nextInt(1 << 32)}'))
      ..createSync(exclusive: true);
    try {
      staged
        ..writeAsBytesSync(bytes)
        ..renameSync(_path(name));
    } on FileSystemException {
      staged.deleteSync();
      return;
    }
    if (_dropped) return;
    _dropped = true;
    final oldest = DateTime.now().subtract(_kept);
    for (final entry in directory.listSync(followLinks: false)) {
      if (entry is File &&
          _own.hasMatch(entry.uri.pathSegments.last) &&
          entry.lastModifiedSync().isBefore(oldest)) {
        entry.deleteSync();
      }
    }
  });

  /// The directory, which is made if it is not there, or null if it cannot be.
  Directory? get directory {
    Directory? made;
    _attempt(() => made = _created());
    return made;
  }

  /// The directory. Only its user can enter it, as one made for temporary
  /// files.
  Directory _created() {
    final directory = Directory(_directory);
    if (directory.existsSync()) return directory;
    final parent = directory.parent..createSync(recursive: true);
    final made = parent.createTempSync('dartc-');
    try {
      return made.renameSync(_directory);
    } on FileSystemException {
      // Another compilation may have made it.
      made.deleteSync();
      return directory;
    }
  }

  static void _attempt(void Function() action) {
    try {
      action();
    } on FileSystemException {
      // The next compilation does without it.
    }
  }
}
