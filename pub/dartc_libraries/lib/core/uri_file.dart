part of 'core.dart';

/// An http URI, whose [path] has no escapes.
_Uri _webUri(
  String scheme,
  String authority,
  String path,
  Map<String, dynamic>? parameters,
) {
  final parsed = _UriParser(authority, authority.length);
  if (authority.isNotEmpty) {
    parsed._readAuthority(0, authority.length);
  }
  return _Uri.of(
    scheme: scheme,
    userInfo: parsed._userInfo ?? '',
    host: authority.isEmpty ? null : parsed._wholeHost,
    port: parsed._port?.toString(),
    path: _escaped(path, _UriSet.path),
    query: _query(null, parameters),
  );
}

Uri _fileUri(String path) => _Uri.of(
  scheme: path.startsWith('/') ? 'file' : '',
  path: _escaped(path, _UriSet.path),
);

/// An absolute URI if the first segment is empty.
Uri _segmentsUri(List<String> segments, String? host) {
  final path = _path(null, segments)!;
  final isFile = host != null || path.startsWith('/');
  return _Uri.of(scheme: isFile ? 'file' : '', host: host, path: path);
}

Uri _windowsFileUri(String path) {
  var isLiteral = false;
  if (path.startsWith(r'\\?\')) {
    isLiteral = true;
    path = path.startsWith(r'UNC\', 4)
        ? r'\\' + path.substring(8)
        : path.substring(4);
    if (!path.startsWith(r'\\') && !_startsWithDrive(path)) {
      throw ArgumentError.value(path, 'path', 'Not an absolute path');
    }
  }
  if (!isLiteral) path = path.replaceAll('/', r'\');
  final segments = path.split(r'\');
  if (path.startsWith(r'\\')) {
    // The first two are empty, and then comes the server.
    final share = segments.sublist(3);
    _checkWindowsNames(share);
    return _segmentsUri(['', ...share], _constructedHost(segments[2]));
  }
  if (path.length > 1 && path.codeUnitAt(1) == 0x3a) {
    if (!_startsWithDrive(path)) {
      throw ArgumentError.value(path, 'path', 'A drive without its root');
    }
    _checkWindowsNames(segments.sublist(1));
    return _segmentsUri(['', ...segments], null);
  }
  _checkWindowsNames(segments);
  return _segmentsUri(segments, null);
}

/// Whether [path] begins with a drive and its root, as in `C:\`.
bool _startsWithDrive(String path) =>
    path.length > 2 && _isDrive(path.substring(0, 2)) && path[2] == r'\';

bool _isDrive(String segment) {
  if (segment.length != 2 || segment.codeUnitAt(1) != 0x3a) return false;
  final letter = (segment.codeUnitAt(0) | 0x20) - 0x61;
  return letter >= 0 && letter < 26;
}

void _checkWindowsNames(Iterable<String> names) {
  for (final name in names) {
    if (!_isWindowsName(name)) {
      throw ArgumentError.value(name, 'path', 'Not a name on Windows');
    }
  }
}

bool _isWindowsName(String name) {
  for (var i = 0; i < name.length; i++) {
    if (r'"*/:<>?\|'.contains(name[i])) return false;
  }
  return true;
}

String _toPath(_Uri uri) {
  if (uri.host.isNotEmpty) {
    throw UnsupportedError('A file path has no host: $uri');
  }
  final segments = uri.pathSegments;
  for (final segment in segments) {
    if (segment.contains('/')) {
      throw UnsupportedError('A name has a slash: $uri');
    }
  }
  return (uri.hasAbsolutePath ? '/' : '') + segments.join('/');
}

String _toWindowsPath(_Uri uri) {
  final segments = uri.pathSegments;
  final hasDrive =
      uri.host.isEmpty && segments.isNotEmpty && _isDrive(segments.first);
  for (final segment in hasDrive ? segments.skip(1) : segments) {
    if (!_isWindowsName(segment)) {
      throw UnsupportedError('Not a name on Windows: $segment');
    }
  }
  final path = segments.join(r'\');
  if (uri.host.isNotEmpty) return '\\\\${uri.host}\\$path';
  if (!hasDrive) return uri.hasAbsolutePath ? '\\$path' : path;
  return segments.length == 1 ? '$path\\' : path;
}
