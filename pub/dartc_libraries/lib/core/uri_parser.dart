part of 'core.dart';

/// Finds the components of a URI by the grammar of RFC 3986. A text in normal
/// form becomes the text of the result.
final class _UriParser(final String _source, final int _end) {
  /// Whether all components so far are normal.
  bool _isNormal = true;

  String? _userInfo;
  String? _host;
  int? _port;

  /// The places in the text for the case that all is normal.
  int _hostStart = 0;
  int _hostEnd = 0;

  _Uri parse(int start) {
    final schemeEnd = _findScheme(start);
    final scheme = _source.substring(start, schemeEnd).toLowerCase();
    if (!_source.startsWith(scheme, start)) _isNormal = false;
    final afterScheme = scheme.isEmpty ? start : schemeEnd + 1;
    var pathStart = afterScheme;
    if (afterScheme + 2 <= _end && _source.startsWith('//', afterScheme)) {
      pathStart = _firstOf('/?#', afterScheme + 2);
      _readAuthority(afterScheme + 2, pathStart, scheme);
    } else {
      _hostEnd = pathStart;
      if (scheme == 'file') _isNormal = false;
    }
    final queryStart = _firstOf('?#', pathStart);
    final fragmentStart = _firstOf('#', queryStart);

    final path = _read(pathStart, queryStart, _UriClass.path);
    final query = _read(queryStart + 1, fragmentStart, _UriClass.query);
    final fragment = _read(fragmentStart + 1, _end, _UriClass.query);
    if (_isNormal &&
        (scheme == 'data' || !_hasDotSegment(_source, pathStart, queryStart))) {
      return _Uri(
        _source.substring(start, _end),
        schemeEnd - start,
        _host == null ? 0 : _hostStart - start,
        _hostEnd - start,
        pathStart - start,
        queryStart - start,
        fragmentStart - start,
      );
    }
    return _Uri.of(
      scheme: scheme,
      userInfo: _userInfo ?? '',
      host: _host,
      port: _port,
      path: path!,
      query: query,
      fragment: fragment,
    );
  }

  /// The place of the colon after the scheme, or [start] without one.
  int _findScheme(int start) {
    final colon = _firstOf(':/?#', start);
    if (colon == _end || _source.codeUnitAt(colon) != 0x3a) return start;
    final last = _schemeEnd(_source, start, colon);
    if (last < colon || colon == start) {
      throw FormatException('Not a scheme', _source, last);
    }
    return colon;
  }

  int _firstOf(String delimiters, int at) {
    while (at < _end && !delimiters.contains(_source[at])) {
      at++;
    }
    return at;
  }

  /// The component in its normal form, or null if its delimiter is not there.
  String? _read(int start, int end, int set) {
    if (start > end) return null;
    final normal = _normalComponent(_source, start, end, set);
    if (normal == null) return _source.substring(start, end);
    _isNormal = false;
    return normal;
  }

  void _readAuthority(int start, int end, String scheme) {
    final at = _source.substring(start, end).lastIndexOf('@');
    if (at >= 0) {
      _userInfo = _read(start, start + at, _UriClass.userInfo);
      if (at == 0) _isNormal = false;
    }
    _hostStart = start + at + 1;
    final bracket = _source.startsWith('[', _hostStart)
        ? _source.indexOf(']', _hostStart)
        : _hostStart;
    final colon = _source.indexOf(':', bracket < 0 ? _hostStart : bracket);
    _hostEnd = colon < 0 || colon > end ? end : colon;
    final host = _host = _normalHost(_source, _hostStart, _hostEnd);
    if (!_source.startsWith(host, _hostStart)) _isNormal = false;
    if (_hostEnd == end) return;

    // A port can be empty.
    final digits = _source.substring(_hostEnd + 1, end);
    final port = digits.isEmpty
        ? null
        : _parseDigits(digits, 0, digits.length, 10, false);
    if (port == null && digits.isNotEmpty) {
      throw FormatException('Not a port', _source, _hostEnd + 1);
    }
    _port = port;
    if (port == null || port == _defaultPort(scheme) || '$port' != digits) {
      _isNormal = false;
    }
  }
}
