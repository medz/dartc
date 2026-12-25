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
  final last = _UriSet.scheme.endIn(text, start, end);
  if (last == start) return start;
  final letter = (_unitAt(text, start) | 0x20) - 0x61;
  return letter < 0 || letter > 25 ? start : last;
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
    ? _constructedHost('[$host]')
    : _normalHost(host, 0, host.length) ?? host;

/// The normal form of the host between [start] and [end] with the brackets of
/// an address, or null if it is this text.
String? _normalHost(String text, int start, int end) {
  if (start < end && text.codeUnitAt(start) == 0x5b) {
    if (text.codeUnitAt(end - 1) != 0x5d) {
      throw FormatException("No ']' after the address", text, end);
    }
    final address = '[${_address(text, start + 1, end - 1)}]';
    return _hasTextAt(text, start, address) ? null : address;
  }
  if (_UriSet.lowerHost.normalEnd(text, start, end) == end) return null;
  final delimiter = _UriSet.delimiters.startIn(text, start, end);
  if (delimiter < end) {
    throw FormatException('Not a character of a host', text, delimiter);
  }
  return _lowerHost(_component(text.substring(start, end), _UriSet.host));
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
    if (!isWhole || _UriSet.userInfo.endIn(text, dot + 1, end) < end) {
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
  final name = _component(text.substring(from, end), _UriSet.unreserved);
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
    return path == null ? null : _component(path, _UriSet.path);
  }
  if (path != null) {
    throw ArgumentError('Both path and pathSegments specified');
  }
  return segments
      .map((segment) => _escaped(segment, _UriSet.segment))
      .join('/');
}

/// The query of either argument, or null without one.
String? _query(String? query, Map<String, dynamic>? parameters) {
  if (parameters == null) {
    return query == null ? null : _component(query, _UriSet.query);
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

/// The dots of the segment that begins at [at] in a path until [end], or zero
/// if it is neither `.` nor `..`. The path is normal but for those, so [text]
/// is narrow.
int _dotsAt(String text, int at, int end) {
  if (at == end || narrowUnitAt(text, at) != 0x2e) return 0;
  final next = at + 1 < end && narrowUnitAt(text, at + 1) == 0x2e
      ? at + 2
      : at + 1;
  return next == end || narrowUnitAt(text, next) == 0x2f ? next - at : 0;
}

/// The first segment from [start] on that is `.` or `..`, or [end].
int _firstDots(String text, int start, int end) {
  // Few paths have more than one dot, and each segment has a slash.
  for (var from = start; ;) {
    final dot = _indexOfUnit(text, 0x2e, from, end);
    if (dot < 0) return end;
    final isFirst = dot == start || narrowUnitAt(text, dot - 1) == 0x2f;
    if (isFirst && _dotsAt(text, dot, end) > 0) return dot;
    from = dot + 1;
  }
}

/// Whether [path], which is normal but for dots, begins with a slash.
bool _hasRoot(String path) => path.isNotEmpty && narrowUnitAt(path, 0) == 0x2f;

/// [path] without `.` segments and the `..` that follow another segment. Those
/// at the start stay if [isRelative], when nothing is known before them. Else
/// the slash before a `..` stays.
/// [Remove dot segments](https://www.rfc-editor.org/rfc/rfc3986#section-5.2.4)
String _withoutDots(String path, bool isRelative) {
  final length = path.length, root = _hasRoot(path) ? 1 : 0;
  var at = _firstDots(path, root, length);
  if (at == length) return path;
  // Each segment is written with its slash, which `..` at the end has not yet.
  final units = NarrowText(length + 1)..copyText(0, path, 0, at);
  // No `..` takes away what is before [fixed].
  var to = at, fixed = root;
  while (at < length) {
    final dots = _dotsAt(path, at, length);
    if (dots == 0) {
      int unit;
      do {
        unit = narrowUnitAt(path, at++);
        units[to++] = unit;
      } while (unit != 0x2f && at < length);
      continue;
    }
    at += dots + 1;
    if (dots == 1) continue;
    if (to > fixed) {
      do {
        to--;
      } while (to > fixed && units[to - 1] != 0x2f);
      if (to == 0 && !isRelative) {
        units[0] = 0x2f;
        fixed = to = 1;
      }
    } else if (isRelative) {
      units[to] = units[to + 1] = 0x2e;
      units[to + 2] = 0x2f;
      fixed = to += 3;
    }
  }
  if (to == 0) return isRelative ? './' : '';
  final result = (NarrowText(to)..copy(0, units, 0, to)).finish();
  // An empty segment at the start would make the path absolute.
  return isRelative && units[0] == 0x2f ? './$result' : result;
}
