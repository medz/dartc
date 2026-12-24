part of 'core.dart';

/// Finds the components of a URI by the grammar of RFC 3986. A text in normal
/// form becomes the text of the result.
final class _UriParser(final String _source, final int _end) {
  /// Whether all components so far are normal.
  bool _isNormal = true;

  String? _userInfo;

  /// The host if it is not normal.
  String? _host;
  int? _port;

  /// The places in the text.
  int _hostStart = 0;
  int _hostEnd = 0;

  _Uri parse(int start) {
    final schemeEnd = _findScheme(start);
    final afterScheme = schemeEnd == start ? start : schemeEnd + 1;
    final hasAuthority =
        _isAt(0x2f, afterScheme) && _isAt(0x2f, afterScheme + 1);
    var pathStart = afterScheme;
    if (hasAuthority) {
      pathStart = _UriSet.authorityEnd.startIn(_source, afterScheme + 2, _end);
      _readAuthority(afterScheme + 2, pathStart);
      // The scheme says which port is left out, if it is normal.
      if (_port case final port?
          when port == _defaultPort(_source.substring(start, schemeEnd))) {
        _isNormal = false;
      }
    } else {
      _hostEnd = pathStart;
      if (pathStart > start && _isScheme('file', start, schemeEnd))
        _isNormal = false;
    }
    final queryStart = _skip(pathStart, _UriSet.path, _UriSet.pathEnd);
    final fragmentStart = queryStart == _end
        ? _end
        : _skip(queryStart, _UriSet.query, _UriSet.fragmentStart);
    if (fragmentStart < _end &&
        _UriSet.query.normalEnd(_source, fragmentStart + 1, _end) < _end) {
      _isNormal = false;
    }
    if (_isNormal) {
      final text = _textBetween(_source, start, _end);
      final end = queryStart - start;
      var from = pathStart - start;
      // Each `..` at the start of a relative reference stays.
      while (pathStart == start &&
          from + 3 <= end &&
          _dotsAt(text, from, end) == 2) {
        from += 3;
      }
      if (_firstDots(text, from, end) == end ||
          !hasAuthority && _isScheme('data', start, schemeEnd)) {
        return _Uri(
          text,
          schemeEnd - start,
          hasAuthority ? _hostStart - start : 0,
          _hostEnd - start,
          pathStart - start,
          end,
          fragmentStart - start,
        );
      }
    }
    return _Uri.of(
      scheme: _source.substring(start, schemeEnd).toLowerCase(),
      userInfo: _userInfo ?? '',
      host: hasAuthority ? _wholeHost : null,
      port: _port?.toString(),
      path: _read(pathStart, queryStart, _UriSet.path)!,
      query: _read(queryStart + 1, fragmentStart, _UriSet.query),
      fragment: _read(fragmentStart + 1, _end, _UriSet.query),
    );
  }

  /// The normal host with the brackets of an address.
  String get _wholeHost => _host ?? _source.substring(_hostStart, _hostEnd);

  bool _isAt(int unit, int at) => at < _end && _unitAt(_source, at) == unit;

  bool _isScheme(String scheme, int start, int end) =>
      end - start == scheme.length && _hasTextAt(_source, start, scheme);

  /// The place of the colon after the scheme, or [start] without one.
  int _findScheme(int start) {
    final last = _schemeEnd(_source, start, _end);
    if (last == _end) return start;
    if (last == start || _unitAt(_source, last) != 0x3a) {
      final next = _UriSet.schemeEnd.startIn(_source, last, _end);
      if (!_isAt(0x3a, next)) return start;
      throw FormatException('Not a scheme', _source, last);
    }
    if (_UriSet.lowerScheme.endIn(_source, start, last) < last) {
      _isNormal = false;
    }
    return last;
  }

  /// The end of the component at [start], which can have [allowed] and stops
  /// before one of [ends].
  int _skip(int start, _UriSet allowed, _UriSet ends) {
    final at = allowed.endIn(_source, start, _end);
    if (at == _end) return at;
    final end = ends.startIn(_source, at, _end);
    if (at < end && allowed.normalEnd(_source, at, end) < end) {
      _isNormal = false;
    }
    return end;
  }

  /// The component in its normal form, or null if its delimiter is not there.
  String? _read(int start, int end, _UriSet set) =>
      start > end ? null : _component(_source.substring(start, end), set);

  void _readAuthority(int start, int end) {
    var hostStart = end;
    while (hostStart > start && _unitAt(_source, hostStart - 1) != 0x40) {
      hostStart--;
    }
    _hostStart = hostStart;
    if (hostStart > start) {
      final last = hostStart - 1;
      _userInfo = _read(start, last, _UriSet.userInfo);
      if (last == start ||
          _UriSet.userInfo.normalEnd(_source, start, last) < last) {
        _isNormal = false;
      }
    }
    final bracket = hostStart < end && _isAt(0x5b, hostStart)
        ? _indexOfUnit(_source, 0x5d, hostStart, end)
        : hostStart;
    final from = bracket < 0 ? hostStart : bracket;
    final colon = _indexOfUnit(_source, 0x3a, from, end);
    final hostEnd = _hostEnd = colon < 0 ? end : colon;
    _host = _normalHost(_source, hostStart, hostEnd);
    if (_host != null) _isNormal = false;
    if (hostEnd == end) return;

    // A port can be empty.
    final digits = _source.substring(hostEnd + 1, end);
    final port = digits.isEmpty
        ? null
        : _parseDigits(digits, 0, digits.length, 10, false);
    if (port == null && digits.isNotEmpty) {
      throw FormatException('Not a port', _source, hostEnd + 1);
    }
    _port = port;
    if (port == null || '$port' != digits) _isNormal = false;
  }
}
