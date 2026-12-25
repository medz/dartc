part of 'core.dart';

/// A URI as its text, which is ASCII, and the places where the components begin.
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
    String? port,
    required String path,
    String? query,
    String? fragment,
  }) {
    if (port == '${_defaultPort(scheme)}') port = null;
    if (host == null) {
      final needsHost = userInfo.isNotEmpty || port != null || scheme == 'file';
      if (needsHost) host = '';
    }
    final isRelative = scheme.isEmpty && host == null && !_hasRoot(path);
    if (host != null && path.isNotEmpty && !_hasRoot(path)) {
      path = '/$path';
    }
    // The content of a data URI is no path.
    if (scheme != 'data' || host != null) path = _withoutDots(path, isRelative);
    if (isRelative) path = _withoutScheme(path);
    if (host == null && path.startsWith('//')) host = '';

    final colon = scheme.isEmpty ? '' : ':';
    var hostStart = 0, hostEnd = scheme.length + colon.length;
    var pathStart = hostEnd, text = path;
    if (host != null) {
      final user = userInfo.isEmpty ? '' : '$userInfo@';
      final end = port == null ? '' : ':$port';
      hostStart = hostEnd + 2 + user.length;
      hostEnd = hostStart + host.length;
      pathStart = hostEnd + end.length;
      text = '$scheme$colon//$user$host$end$path';
    } else if (scheme.isNotEmpty) {
      text = '$scheme:$path';
    }
    final queryStart = text.length;
    if (query != null) text = '$text?$query';
    final fragmentStart = text.length;
    if (fragment != null) text = '$text#$fragment';
    return _Uri(
      text,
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
    return colon > 0 && colon < path.length && narrowUnitAt(path, colon) == 0x3a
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
    // An address of a version after 6 keeps its brackets.
    final isAddress = _text.startsWith('[', _hostStart);
    return isAddress && !_text.startsWith('v', _hostStart + 1)
        ? _text.substring(_hostStart + 1, _hostEnd - 1)
        : _text.substring(_hostStart, _hostEnd);
  }

  /// The host with the brackets of an address, or null without an authority.
  String? get _wholeHost =>
      hasAuthority ? _text.substring(_hostStart, _hostEnd) : null;

  String? get _explicitPort =>
      hasPort ? _text.substring(_hostEnd + 1, _pathStart) : null;

  @override
  int get port => switch (_explicitPort) {
    final port? => int.parse(port),
    null => _defaultPort(scheme),
  };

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
  bool get hasAbsolutePath =>
      !hasEmptyPath && narrowUnitAt(_text, _pathStart) == 0x2f;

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
      scheme.length == _schemeLength &&
      (_hasTextAt(_text, 0, scheme) || _startsIgnoringCase(_text, scheme));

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
        : _component(userInfo, _UriSet.userInfo),
    host: host == null ? _wholeHost : _constructedHost(host),
    port: port?.toString() ?? _explicitPort,
    path: _path(path, pathSegments) ?? this.path,
    query: _query(query, queryParameters) ?? (hasQuery ? this.query : null),
    fragment: fragment == null
        ? (hasFragment ? this.fragment : null)
        : _component(fragment, _UriSet.query),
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
    if (other.hasAuthority) return hasScheme ? _withScheme(other) : other;
    if (other.hasEmptyPath) {
      return other.hasQuery
          ? _continued(_queryStart, other, 0)
          : _continued(_fragmentStart, other, 0);
    }
    if (other.hasAbsolutePath) return _continued(_pathStart, other, 0);
    if (hasAuthority) return _continuedPath(other);
    return _Uri.of(
      scheme: scheme,
      path:
          _text.substring(_pathStart, _directoryEnd(_queryStart)) + other.path,
      query: other.hasQuery ? other.query : null,
      fragment: other.hasFragment ? other.fragment : null,
    );
  }

  /// The scheme of this before [other], which has an authority.
  _Uri _withScheme(_Uri other) {
    final start = _schemeLength + 1;
    var text = other._text, moved = start;
    if (other.hasPort && other.port == _defaultPort(scheme)) {
      text = text.replaceRange(other._hostEnd, other._pathStart, '');
      moved -= other._pathStart - other._hostEnd;
    }
    return _Uri(
      _joined(start, text, 0),
      _schemeLength,
      other._hostStart + start,
      other._hostEnd + start,
      other._pathStart + moved,
      other._queryStart + moved,
      other._fragmentStart + moved,
    );
  }

  /// The relative path of [other] after the directory of this. Only the start
  /// of [other] can have segments of dots, and a slash follows each.
  _Uri _continuedPath(_Uri other) {
    final text = other._text, length = other._queryStart;
    var end = _directoryEnd(_queryStart), from = 0;
    if (_dotsAt(text, 0, length) == 1) from = 2;
    while (_dotsAt(text, from, length) == 2) {
      from += 3;
      if (end > _pathStart) end = _directoryEnd(end - 1);
    }
    return _continued(end, other, from);
  }

  /// The end of the last slash of the path before [end], or [_pathStart].
  int _directoryEnd(int end) {
    var at = end;
    while (at > _pathStart && narrowUnitAt(_text, at - 1) != 0x2f) {
      at--;
    }
    return at;
  }

  /// This up to [end] and then [other], which has no authority, from [from] on.
  _Uri _continued(int end, _Uri other, int from) {
    // Only the first slash of the path can be missing between the two.
    final needsSlash =
        end == _pathStart && !other.hasEmptyPath && !other.hasAbsolutePath;
    final text = needsSlash
        ? '${_text.substring(0, end)}/${other._text.substring(from)}'
        : _joined(end, other._text, from);
    final moved = text.length - other._text.length;
    return _Uri(
      text,
      _schemeLength,
      _hostStart,
      _hostEnd,
      _pathStart,
      other.hasEmptyPath ? _queryStart : other._queryStart + moved,
      other._fragmentStart + moved,
    );
  }

  /// The text of this up to [end], and then [other] from [from] on.
  String _joined(int end, String other, int from) {
    final count = other.length - from;
    return (NarrowText(end + count)
          ..copyText(0, _text, 0, end)
          ..copyText(end, other, from, count))
        .finish();
  }
}
