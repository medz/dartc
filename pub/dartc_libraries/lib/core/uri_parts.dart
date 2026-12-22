part of 'core.dart';

/// The normal scheme of [scheme], which can be empty.
String _scheme(String scheme) {
  final end = _schemeEnd(scheme, 0, scheme.length);
  if (end != scheme.length) {
    throw FormatException('Not a scheme', scheme, end);
  }
  return scheme.toLowerCase();
}

/// Where the text from [start] on stops being a scheme.
int _schemeEnd(String text, int start, int end) {
  for (var at = start; at < end; at++) {
    final unit = text.codeUnitAt(at);
    final letter = (unit | 0x20) - 0x61;
    if (!_UriClass.has(unit, _UriClass.scheme) ||
        at == start && (letter < 0 || letter > 25)) {
      return at;
    }
  }
  return end;
}

/// Zero for a scheme without a default port.
int _defaultPort(String scheme) => switch (scheme) {
  'http' => 80,
  'https' => 443,
  _ => 0,
};

/// The normal host of an argument, which can be an IPv6 address without its
/// brackets.
String _constructedHost(String host) =>
    host.contains(':') && !host.startsWith('[')
    ? _normalHost('[$host]', 0, host.length + 2)
    : _normalHost(host, 0, host.length);

/// The normal host between [start] and [end], with the brackets of an address.
String _normalHost(String text, int start, int end) {
  if (start < end && text.codeUnitAt(start) == 0x5b) {
    if (text.codeUnitAt(end - 1) != 0x5d) {
      throw FormatException("No ']' after the address", text, end);
    }
    return '[${_address(text, start + 1, end - 1)}]';
  }
  for (var i = start; i < end; i++) {
    if (':/?#[]@'.contains(text[i])) {
      throw FormatException('Not a character of a host', text, i);
    }
  }
  final name =
      _normalComponent(text, start, end, _UriClass.host) ??
      text.substring(start, end);
  return _lowerHost(name);
}

/// Lower case except for the digits of escapes.
String _lowerHost(String name) {
  if (!name.contains('%')) return name.toLowerCase();
  final result = StringBuffer();
  for (var i = 0; i < name.length;) {
    final count = name.codeUnitAt(i) == 0x25 ? 3 : 1;
    final part = name.substring(i, i + count);
    result.write(count == 3 ? part : part.toLowerCase());
    i += count;
  }
  return result.toString();
}

/// An address in brackets: IPv6, also with a zone as in RFC 6874, or a later
/// version.
String _address(String text, int start, int end) {
  if (start < end && text.codeUnitAt(start) | 0x20 == 0x76) {
    var dot = start + 1;
    while (dot < end && _digitValue(text.codeUnitAt(dot)) < 16) {
      dot++;
    }
    final isWhole =
        dot > start + 1 && dot + 1 < end && text.codeUnitAt(dot) == 0x2e;
    if (!isWhole ||
        !_isAllowed(text.substring(dot + 1, end), _UriClass.userInfo)) {
      throw FormatException('Not an address', text, start);
    }
    return text.substring(start, end).toLowerCase();
  }
  final zone = text.indexOf('%', start);
  final isZoned = zone >= 0 && zone < end;
  final last = isZoned ? zone : end;
  _readIPv6(text, start, last);
  final address = text.substring(start, last).toLowerCase();
  if (!isZoned) return address;
  final from = text.startsWith('%25', zone) ? zone + 3 : zone + 1;
  if (from >= end) throw FormatException('No name of a zone', text, from);
  final name = _component(text.substring(from, end), _UriClass.unreserved);
  return '$address%25$name';
}

/// Reads four decimal bytes without leading zeros to [result].
void _readIPv4(String host, int start, int end, Uint8List result, int offset) {
  var at = start;
  for (var i = 0; i < 4; i++) {
    if (i > 0) {
      if (at == end || host.codeUnitAt(at) != 0x2e) {
        throw FormatException('No four numbers of an IPv4 address', host, at);
      }
      at++;
    }
    final from = at;
    var value = 0;
    for (; at < end; at++) {
      final digit = host.codeUnitAt(at) ^ 0x30;
      if (digit > 9) break;
      value = 10 * value + digit;
      if (value > 255) {
        throw FormatException('Not a byte of an IPv4 address', host, from);
      }
    }
    if (at == from || at > from + 1 && host.codeUnitAt(from) == 0x30) {
      throw FormatException('Not a byte of an IPv4 address', host, from);
    }
    result[offset + i] = value;
  }
  if (at != end) {
    throw FormatException('More than an IPv4 address', host, at);
  }
}

/// Reads groups of hexadecimal digits, of which one `::` leaves some out and an
/// IPv4 address can be the last two.
Uint8List _readIPv6(String host, int start, int end) {
  final result = Uint8List(16);
  var count = 0, gap = -1, at = start;
  if (host.startsWith('::', start) && start + 2 <= end) {
    gap = 0;
    at += 2;
  }
  while (at < end) {
    final from = at;
    var value = 0;
    while (at < end && _digitValue(host.codeUnitAt(at)) < 16) {
      value = value << 4 | _digitValue(host.codeUnitAt(at++));
    }
    if (at < end && host.codeUnitAt(at) == 0x2e && count <= 12) {
      _readIPv4(host, from, end, result, count);
      count += 4;
      at = end;
      break;
    }
    if (at == from || at > from + 4 || count == 16) {
      throw FormatException('Not a group of an IPv6 address', host, from);
    }
    result[count] = value >>> 8;
    result[count + 1] = value & 0xff;
    count += 2;
    if (at == end) break;
    if (host.codeUnitAt(at) != 0x3a || at + 1 == end) {
      throw FormatException('Not an IPv6 address', host, at);
    }
    at++;
    if (host.codeUnitAt(at) == 0x3a) {
      if (gap >= 0) {
        throw FormatException("A second '::' in an address", host, at);
      }
      gap = count;
      at++;
    }
  }
  if (gap < 0 ? count != 16 : count > 14) {
    throw FormatException('Not eight groups of an IPv6 address', host, end);
  }
  if (gap >= 0) {
    result.setRange(gap + 16 - count, 16, result, gap);
    result.fillRange(gap, gap + 16 - count, 0);
  }
  return result;
}

/// The path of either argument, or null without one.
String? _path(String? path, Iterable<String>? segments) {
  if (segments == null) {
    return path == null ? null : _component(path, _UriClass.path);
  }
  if (path != null) {
    throw ArgumentError('Both path and pathSegments specified');
  }
  return segments
      .map((segment) => _escaped(segment, _UriClass.segment))
      .join('/');
}

/// The query of either argument, or null without one.
String? _query(String? query, Map<String, dynamic>? parameters) {
  if (parameters == null) {
    return query == null ? null : _component(query, _UriClass.query);
  }
  if (query != null) {
    throw ArgumentError('Both query and queryParameters specified');
  }
  final result = StringBuffer();
  void add(String key, String? value) {
    if (result.isNotEmpty) result.writeCharCode(0x26);
    result.write(Uri.encodeQueryComponent(key));
    if (value == null || value.isEmpty) return;
    result
      ..writeCharCode(0x3d)
      ..write(Uri.encodeQueryComponent(value));
  }

  parameters.forEach((key, value) {
    if (value is Iterable) {
      for (final String one in value) {
        add(key, one);
      }
    } else {
      add(key, value as String?);
    }
  });
  return result.toString();
}

/// Calls [action] with each parameter of [query]. One without a name is not a
/// parameter.
void _forEachParameter(
  String query,
  Encoding encoding,
  void Function(String key, String value) action,
) {
  for (final part in query.split('&')) {
    final equals = part.indexOf('=');
    final end = equals < 0 ? part.length : equals;
    if (end == 0) continue;
    action(
      _unescaped(part.substring(0, end), encoding, true),
      equals < 0 ? '' : _unescaped(part.substring(end + 1), encoding, true),
    );
  }
}

/// Whether a segment of the path from [start] to [end] is `.` or `..`.
bool _hasDotSegment(String text, int start, int end) {
  var from = start;
  for (var at = start; at <= end; at++) {
    if (at < end && text.codeUnitAt(at) != 0x2f) continue;
    final length = at - from;
    if ((length == 1 || length == 2) &&
        text.codeUnitAt(from) == 0x2e &&
        text.codeUnitAt(at - 1) == 0x2e) {
      return true;
    }
    from = at + 1;
  }
  return false;
}

/// [path] without `.` segments and the `..` that follow another segment. Those
/// at the start stay if [isRelative], when nothing is known before them.
String _withoutDots(String path, bool isRelative) {
  if (!_hasDotSegment(path, 0, path.length)) return path;
  final isAbsolute = path.startsWith('/');
  final segments = path.split('/');
  final result = <String>[];
  var endsOpen = false;
  for (var i = isAbsolute ? 1 : 0; i < segments.length; i++) {
    final segment = segments[i];
    endsOpen = segment == '.' || segment == '..';
    if (!endsOpen) {
      result.add(segment);
    } else if (segment == '..') {
      if (result.isNotEmpty && result.last != '..') {
        result.removeLast();
      } else if (isRelative && !isAbsolute) {
        result.add(segment);
      }
    }
  }
  if (endsOpen) result.add('');
  if (isAbsolute) return '/${result.join('/')}';
  // An empty segment at the start would make the path absolute or empty.
  if (result.first.isEmpty && (isRelative || result.length > 1)) {
    result.insert(0, '.');
  }
  return result.join('/');
}
