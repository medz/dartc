part of 'core.dart';

/// A URI as its text and the places where the components begin.
final class _Uri(
  final String _text,

  /// The place of the colon after the scheme, or zero without one.
  final int _schemeLength,

  /// Zero without an authority.
  final int _hostStart,

  /// The place of the colon before the port, or [_pathStart].
  final int _hostEnd,
  final int _pathStart,

  /// The place of the `?`, or [_fragmentStart].
  final int _queryStart,

  /// The place of the `#`, or the length of the text.
  final int _fragmentStart,
) implements Uri {
  factory http(
    String authority, [
    String path = '',
    Map<String, dynamic>? parameters,
  ]) => _webUri('http', authority, path, parameters);

  factory https(
    String authority, [
    String path = '',
    Map<String, dynamic>? parameters,
  ]) => _webUri('https', authority, path, parameters);

  /// Joins components, each of which is normal, so that a parser finds the same
  /// ones in the text.
  factory of({
    required String scheme,
    String userInfo = '',
    String? host,
    int? port,
    required String path,
    String? query,
    String? fragment,
  }) {
    if (host == null) {
      final needsHost = userInfo.isNotEmpty || port != null || scheme == 'file';
      if (needsHost) host = '';
    }
    final isRelative = scheme.isEmpty && host == null && !path.startsWith('/');
    // The content of a data URI is no path.
    if (scheme != 'data') path = _withoutDots(path, isRelative);
    if (isRelative) path = _withoutScheme(path);
    if (host == null && path.startsWith('//')) host = '';
    if (host != null && path.isNotEmpty && !path.startsWith('/')) {
      path = '/$path';
    }

    final text = StringBuffer(scheme);
    if (scheme.isNotEmpty) text.write(':');
    var hostStart = 0, hostEnd = text.length;
    if (host != null) {
      text.write('//');
      if (userInfo.isNotEmpty)
        text
          ..write(userInfo)
          ..write('@');
      hostStart = text.length;
      text.write(host);
      hostEnd = text.length;
      if (port != null && port != _defaultPort(scheme)) {
        text
          ..write(':')
          ..write(port);
      }
    }
    final pathStart = text.length;
    text.write(path);
    final queryStart = text.length;
    if (query != null)
      text
        ..write('?')
        ..write(query);
    final fragmentStart = text.length;
    if (fragment != null)
      text
        ..write('#')
        ..write(fragment);
    return _Uri(
      text.toString(),
      scheme.length,
      hostStart,
      hostEnd,
      pathStart,
      queryStart,
      fragmentStart,
    );
  }

  /// Escapes the colon that would make the start of [path] a scheme.
  static String _withoutScheme(String path) {
    final colon = _schemeEnd(path, 0, path.length);
    return colon > 0 && path.startsWith(':', colon)
        ? path.replaceRange(colon, colon + 1, '%3A')
        : path;
  }

  @override
  String get scheme => _text.substring(0, _schemeLength);

  /// Where the authority begins, if there is one.
  int get _authorityStart => _schemeLength == 0 ? 2 : _schemeLength + 3;

  @override
  String get authority =>
      hasAuthority ? _text.substring(_authorityStart, _pathStart) : '';

  @override
  String get userInfo => _hostStart > _authorityStart
      ? _text.substring(_authorityStart, _hostStart - 1)
      : '';

  @override
  String get host {
    if (!hasAuthority) return '';
    final isAddress = _text.startsWith('[', _hostStart);
    return isAddress
        ? _text.substring(_hostStart + 1, _hostEnd - 1)
        : _text.substring(_hostStart, _hostEnd);
  }

  /// The host with the brackets of an address, or null without an authority.
  String? get _wholeHost =>
      hasAuthority ? _text.substring(_hostStart, _hostEnd) : null;

  int? get _explicitPort =>
      hasPort ? int.parse(_text.substring(_hostEnd + 1, _pathStart)) : null;

  @override
  int get port => _explicitPort ?? _defaultPort(scheme);

  @override
  String get path => _text.substring(_pathStart, _queryStart);

  @override
  String get query =>
      hasQuery ? _text.substring(_queryStart + 1, _fragmentStart) : '';

  @override
  String get fragment => hasFragment ? _text.substring(_fragmentStart + 1) : '';

  @override
  late final List<String> pathSegments = _readPathSegments();

  List<String> _readPathSegments() {
    final start = hasAbsolutePath ? _pathStart + 1 : _pathStart;
    if (start == _queryStart) return const [];
    return List.unmodifiable(
      _text.substring(start, _queryStart).split('/').map(Uri.decodeComponent),
    );
  }

  @override
  late final Map<String, String> queryParameters = Map.unmodifiable(
    Uri.splitQueryString(query),
  );

  @override
  late final Map<String, List<String>> queryParametersAll =
      _readAllParameters();

  Map<String, List<String>> _readAllParameters() {
    final result = <String, List<String>>{};
    _forEachParameter(
      query,
      utf8,
      (key, value) => (result[key] ??= []).add(value),
    );
    return Map.unmodifiable(
      result.map(
        (key, values) => MapEntry(key, List<String>.unmodifiable(values)),
      ),
    );
  }

  @override
  bool get isAbsolute => hasScheme && !hasFragment;

  @override
  bool get hasScheme => _schemeLength > 0;

  @override
  bool get hasAuthority => _hostStart > 0;

  @override
  bool get hasPort => _hostEnd < _pathStart;

  @override
  bool get hasQuery => _queryStart < _fragmentStart;

  @override
  bool get hasFragment => _fragmentStart < _text.length;

  @override
  bool get hasEmptyPath => _pathStart == _queryStart;

  @override
  bool get hasAbsolutePath => _text.startsWith('/', _pathStart);

  @override
  String get origin {
    if (scheme != 'http' && scheme != 'https') {
      throw StateError('Origin is only for http and https: $this');
    }
    if (_hostStart == _hostEnd) throw StateError('No host: $this');
    final start = _text.substring(0, _authorityStart);
    return start + _text.substring(_hostStart, _pathStart);
  }

  @override
  bool isScheme(String scheme) =>
      scheme.length == _schemeLength && scheme.toLowerCase() == this.scheme;

  @override
  String toFilePath({bool? windows}) {
    if (hasScheme && !isScheme('file')) {
      throw UnsupportedError('Not a file URI: $this');
    }
    if (hasQuery || hasFragment) {
      throw UnsupportedError('A file has no query or fragment: $this');
    }
    return windows ?? isWindows ? _toWindowsPath(this) : _toPath(this);
  }

  @override
  UriData? get data =>
      isScheme('data') ? UriData.fromUri(removeFragment()) : null;

  @override
  int get hashCode => _text.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is Uri && other.toString() == _text;

  @override
  String toString() => _text;

  @override
  Uri replace({
    String? scheme,
    String? userInfo,
    String? host,
    int? port,
    String? path,
    Iterable<String>? pathSegments,
    String? query,
    Map<String, dynamic /*String?|Iterable<String>*/>? queryParameters,
    String? fragment,
  }) => _Uri.of(
    scheme: scheme == null ? this.scheme : _scheme(scheme),
    userInfo: userInfo == null
        ? this.userInfo
        : _component(userInfo, _UriClass.userInfo),
    host: host == null ? _wholeHost : _constructedHost(host),
    port: port ?? _explicitPort,
    path: _path(path, pathSegments) ?? this.path,
    query: _query(query, queryParameters) ?? (hasQuery ? this.query : null),
    fragment: fragment == null
        ? (hasFragment ? this.fragment : null)
        : _component(fragment, _UriClass.query),
  );

  @override
  Uri removeFragment() => hasFragment
      ? _Uri(
          _text.substring(0, _fragmentStart),
          _schemeLength,
          _hostStart,
          _hostEnd,
          _pathStart,
          _queryStart,
          _fragmentStart,
        )
      : this;

  @override
  Uri normalizePath() => this;

  @override
  Uri resolve(String reference) => resolveUri(Uri.parse(reference));

  @override
  Uri resolveUri(Uri reference) {
    if (reference.hasScheme) return reference;
    final other = reference is _Uri
        ? reference
        : _UriParser('$reference', '$reference'.length).parse(0);
    final fragment = other.hasFragment ? other.fragment : null;
    if (other.hasAuthority) {
      return _Uri.of(
        scheme: scheme,
        userInfo: other.userInfo,
        host: other._wholeHost,
        port: other._explicitPort,
        path: other.path,
        query: other.hasQuery ? other.query : null,
        fragment: fragment,
      );
    }
    final hasOwnQuery = other.hasQuery || !other.hasEmptyPath;
    final source = hasOwnQuery ? other : this;
    return _Uri.of(
      scheme: scheme,
      userInfo: userInfo,
      host: _wholeHost,
      port: _explicitPort,
      path: _resolvedPath(other),
      query: source.hasQuery ? source.query : null,
      fragment: fragment,
    );
  }

  String _resolvedPath(_Uri reference) {
    if (reference.hasEmptyPath) return path;
    if (reference.hasAbsolutePath) return reference.path;
    if (hasAuthority && hasEmptyPath) return '/${reference.path}';
    final base = path;
    return base.substring(0, base.lastIndexOf('/') + 1) + reference.path;
  }
}
