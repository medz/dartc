part of 'io.dart';

/// Whether [path] has a separator at [at].
bool _isSeparator(String path, int at) =>
    path.startsWith('/', at) || system.isWindows && path.startsWith(r'\', at);

/// How many characters of [path] name where it starts: a slash, and on Windows
/// a drive or a server.
int _rootOf(String path) {
  if (system.isWindows) {
    if (path.startsWith(r'\\')) {
      final end = path.indexOf(RegExp(r'[/\\]'), 2);
      return end < 0 ? path.length : end + 1;
    }
    if (path.startsWith(RegExp('[a-zA-Z]:')) && _isSeparator(path, 2)) return 3;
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
