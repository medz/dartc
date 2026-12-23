part of 'io.dart';

/// The values of one name.
final class _Field(var String name) {
  final values = <String>[];

  /// Whether each value needs a line of its own.
  var isUnfolded = false;
}

/// The fields of a message for a peer that speaks HTTP/1.[_minor].
final class _Headers(final int _minor, final int _defaultPort)
    implements HttpHeaders {
  /// The fields by their names in lower case.
  final _fields = <String, _Field>{};

  /// Whether the message was sent or received.
  var _isFixed = false;

  static const _single = {
    HttpHeaders.contentLengthHeader,
    HttpHeaders.contentTypeHeader,
    HttpHeaders.dateHeader,
    HttpHeaders.expiresHeader,
    HttpHeaders.hostHeader,
    HttpHeaders.ifModifiedSinceHeader,
  };

  void _checkMutable() {
    if (_isFixed) throw const HttpException('The headers cannot change');
  }

  static String _key(String name) => _isToken(name)
      ? name.toLowerCase()
      : throw FormatException('Invalid name of a header', name);

  static String _text(Object value) {
    final text = value is DateTime ? HttpDate.format(value) : '$value';
    for (var i = 0; i < text.length; i++) {
      final unit = text.codeUnitAt(i);
      if (unit < 0x20 && unit != 9 || unit == 0x7f || unit > 0xff) {
        throw FormatException('Invalid value of a header', text, i);
      }
    }
    return text;
  }

  /// Adds a value that was received.
  void _addReceived(String name, String value) {
    final key = name.toLowerCase();
    (_fields[key] ??= _Field(key)).values.add(value);
  }

  void _put(String key, Object? value) =>
      value == null ? removeAll(key) : set(key, value);

  @override
  List<String>? operator [](String name) =>
      _fields[name.toLowerCase()]?.values.toList();

  @override
  String? value(String name) => switch (_fields[name.toLowerCase()]?.values) {
    null => null,
    [final only] => only,
    _ => throw HttpException('The header $name has more than one value'),
  };

  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {
    _checkMutable();
    final key = _key(name);
    final texts = value is Iterable<Object?>
        ? [for (final part in value) _text(part!)]
        : [_text(value)];
    final field = _fields[key] ??= _Field(key)
      ..isUnfolded = key == HttpHeaders.setCookieHeader;
    field.name = preserveHeaderCase ? name : key;
    for (final text in texts) {
      if (_single.contains(key)) field.values.clear();
      field.values.add(text);
    }
    if (field.values.isEmpty) _fields.remove(key);
  }

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _checkMutable();
    final key = _key(name);
    final old = _fields.remove(key);
    add(name, value, preserveHeaderCase: preserveHeaderCase);
    if (old != null && old.isUnfolded) _fields[key]?.isUnfolded = true;
  }

  @override
  void remove(String name, Object value) {
    _checkMutable();
    final key = name.toLowerCase();
    final values = _fields[key]?.values;
    if (values == null) return;
    for (final part in value is Iterable<Object?> ? value : [value]) {
      values.remove(_text(part!));
    }
    if (values.isEmpty) _fields.remove(key);
  }

  @override
  void removeAll(String name) {
    _checkMutable();
    _fields.remove(name.toLowerCase());
  }

  @override
  void forEach(void Function(String name, List<String> values) action) {
    for (final field in _fields.values.toList()) {
      action(field.name, field.values.toList());
    }
  }

  @override
  void noFolding(String name) {
    _checkMutable();
    _fields[name.toLowerCase()]?.isUnfolded = true;
  }

  @override
  void clear() {
    _checkMutable();
    _fields.clear();
  }

  DateTime? _date(String name) => switch (_fields[name]?.values) {
    [final date] => HttpDate._tryParse(date),
    _ => null,
  };

  @override
  DateTime? get date => _date(HttpHeaders.dateHeader);
  @override
  set date(DateTime? date) => _put(HttpHeaders.dateHeader, date);
  @override
  DateTime? get expires => _date(HttpHeaders.expiresHeader);
  @override
  set expires(DateTime? date) => _put(HttpHeaders.expiresHeader, date);
  @override
  DateTime? get ifModifiedSince => _date(HttpHeaders.ifModifiedSinceHeader);
  @override
  set ifModifiedSince(DateTime? date) =>
      _put(HttpHeaders.ifModifiedSinceHeader, date);

  /// The host and the port of the header `host`, where a colon can stand
  /// within the brackets of an address.
  (String, int?)? get _authority {
    final text = _fields[HttpHeaders.hostHeader]?.values.first;
    if (text == null) return null;
    final colon = text.indexOf(':', text.indexOf(']') + 1);
    return colon < 0
        ? (text, null)
        : (text.substring(0, colon), int.tryParse(text.substring(colon + 1)));
  }

  void _setAuthority(String? host, int? port) {
    if (host == null) return removeAll(HttpHeaders.hostHeader);
    final name = host.contains(':') && !host.startsWith('[') ? '[$host]' : host;
    set(
      HttpHeaders.hostHeader,
      port == null || port == _defaultPort ? name : '$name:$port',
    );
  }

  @override
  String? get host => _authority?.$1;
  @override
  set host(String? host) => _setAuthority(host, port);
  @override
  int? get port => switch (_authority) {
    null => null,
    (_, final port) => port ?? _defaultPort,
  };
  @override
  set port(int? port) => _setAuthority(host, port);

  @override
  ContentType? get contentType =>
      switch (_fields[HttpHeaders.contentTypeHeader]?.values) {
        [final type, ...] => .parse(type),
        _ => null,
      };
  @override
  set contentType(ContentType? type) =>
      _put(HttpHeaders.contentTypeHeader, type);

  @override
  int get contentLength =>
      switch (_fields[HttpHeaders.contentLengthHeader]?.values) {
        [final length, ...] => int.tryParse(length) ?? -1,
        _ => -1,
      };
  @override
  set contentLength(int length) {
    _put(HttpHeaders.contentLengthHeader, length < 0 ? null : length);
    if (length >= 0) chunkedTransferEncoding = false;
  }

  /// Whether the values of [key], which are lists of tokens, have [token].
  bool _has(String key, String token) {
    for (final value in _fields[key]?.values ?? const <String>[]) {
      for (final part in value.split(',')) {
        if (part.trim().toLowerCase() == token) return true;
      }
    }
    return false;
  }

  /// Adds [token] to the values of [key] or takes it from them.
  void _switch(String key, String token, bool isOn) {
    _checkMutable();
    if (_has(key, token) == isOn) return;
    if (isOn) return add(key, token);
    final left = [
      for (final value in _fields[key]!.values)
        for (final part in value.split(','))
          if (part.trim().toLowerCase() != token) part.trim(),
    ];
    set(key, left);
  }

  @override
  bool get persistentConnection => _minor == 0
      ? _has(HttpHeaders.connectionHeader, 'keep-alive')
      : !_has(HttpHeaders.connectionHeader, 'close');
  @override
  set persistentConnection(bool isPersistent) {
    _switch(HttpHeaders.connectionHeader, 'close', _minor > 0 && !isPersistent);
    if (_minor == 0 || !isPersistent) {
      _switch(HttpHeaders.connectionHeader, 'keep-alive', isPersistent);
    }
  }

  @override
  bool get chunkedTransferEncoding =>
      _has(HttpHeaders.transferEncodingHeader, 'chunked');
  @override
  set chunkedTransferEncoding(bool isChunked) {
    _switch(HttpHeaders.transferEncodingHeader, 'chunked', isChunked);
    if (isChunked) removeAll(HttpHeaders.contentLengthHeader);
  }

  void _write(StringBuffer text) {
    for (final _Field(:name, :values, :isUnfolded) in _fields.values) {
      for (final value in isUnfolded ? values : [values.join(', ')]) {
        text.write('$name: $value\r\n');
      }
    }
  }

  @override
  String toString() {
    final text = StringBuffer();
    _write(text);
    return '$text';
  }
}
