part of 'io.dart';

/// Whether [path] has a separator at [at].
bool _isSeparator(String path, int at) =>
    path.startsWith('/', at) || system.isWindows && path.startsWith(r'\', at);

/// How many characters of [path] name where it starts: a slash, and on Windows
/// a drive or a server.
int _rootOf(String path) {
  // No regular expression, which every program with a path would carry.
  if (system.isWindows) {
    if (path.startsWith(r'\\')) {
      for (var at = 2; at < path.length; at++) {
        if (_isSeparator(path, at)) return at + 1;
      }
      return path.length;
    }
    if (path.length > 2 && path.startsWith(':', 1) && _isSeparator(path, 2)) {
      final drive = path.codeUnitAt(0) | 0x20;
      if (drive >= 0x61 && drive <= 0x7a) return 3;
    }
  }
  return _isSeparator(path, 0) ? 1 : 0;
}

/// Whether [path] says all of where it leads. On Windows, one that starts with
/// a single separator depends on the drive.
bool _isAbsolute(String path) => _rootOf(path) > (system.isWindows ? 1 : 0);

/// The path of [name] in [directory].
String _within(String directory, String name) {
  final end = directory.length;
  return end > 0 && _isSeparator(directory, end - 1)
      ? '$directory$name'
      : '$directory${Platform.pathSeparator}$name';
}
