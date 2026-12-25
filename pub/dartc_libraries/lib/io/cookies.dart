part of 'io.dart';

/// [RFC 6265](https://www.rfc-editor.org/rfc/rfc6265)
final class _Cookie(String name, String value) implements Cookie {
  this : _name = _checkedName(name), _value = _checkedValue(value);

  /// Reads the value of the header `set-cookie`.
  /// [Section 5.2](https://www.rfc-editor.org/rfc/rfc6265#section-5.2)
  factory read(String text) {
    final [first, ...attributes] = text.split(';');
    final (name, value) = _pair(first);
    if (name.isEmpty || value == null) {
      throw FormatException('A cookie needs a name and a value', text);
    }
    final cookie = _Cookie(name, value)..httpOnly = false;
    for (final attribute in attributes) {
      final (name, value) = _pair(attribute);
      cookie._set(name.toLowerCase(), value ?? '');
    }
    return cookie;
  }

  /// The cookies in the values of the header `cookie`. What is none is left
  /// out.
  static List<Cookie> readAll(List<String>? values) => [
    for (final text in values ?? const <String>[])
      for (final part in text.split(';'))
        if (_pair(part) case (final name, final value?)
            when _isToken(name) && _isValue(value))
          _Cookie(name, value),
  ];

  static (String, String?) _pair(String text) {
    final equals = text.indexOf('=');
    return equals < 0
        ? (text.trim(), null)
        : (text.substring(0, equals).trim(), text.substring(equals + 1).trim());
  }

  /// Takes an attribute. What the RFC does not know is ignored.
  void _set(String name, String value) {
    switch (name) {
      case 'expires':
        expires = _parseDate(value) ?? expires;
      case 'max-age':
        final digits = value.startsWith('-') ? value.substring(1) : value;
        maxAge =
            digits.isNotEmpty && digits.codeUnits.every((u) => u ^ 0x30 <= 9)
            ? int.tryParse(value)
            : maxAge;
      case 'domain' when value.isNotEmpty:
        domain = value.startsWith('.') ? value.substring(1) : value;
      case 'path':
        path = value.startsWith('/') ? value : null;
      case 'secure':
        secure = true;
      case 'httponly':
        httpOnly = true;
      case 'samesite':
        sameSite = SameSite.values
            .where((site) => site.name.toLowerCase() == value.toLowerCase())
            .firstOrNull;
    }
  }

  String _name;
  @override
  String get name => _name;
  @override
  set name(String name) => _name = _checkedName(name);

  static String _checkedName(String name) => name.isEmpty || _isToken(name)
      ? name
      : throw FormatException('Invalid name of a cookie', name);

  String _value;
  @override
  String get value => _value;
  @override
  set value(String value) => _value = _checkedValue(value);

  static String _checkedValue(String value) => _isValue(value)
      ? value
      : throw FormatException('Invalid value of a cookie', value);

  static bool _isValue(String value) {
    final isQuoted =
        value.length > 1 && value.startsWith('"') && value.endsWith('"');
    final content = isQuoted ? value.substring(1, value.length - 1) : value;
    return content.codeUnits.every(
      (unit) =>
          unit > 0x20 &&
          unit < 0x7f &&
          unit != 0x22 &&
          unit != 0x2c &&
          unit != 0x3b &&
          unit != 0x5c,
    );
  }

  String? _domain, _path;
  @override
  String? get domain => _domain;
  @override
  set domain(String? domain) => _domain = _checkedAttribute(domain)?.trim();
  @override
  String? get path => _path;
  @override
  set path(String? path) => _path = _checkedAttribute(path);

  static String? _checkedAttribute(String? value) {
    final units = value?.codeUnits ?? const <int>[];
    if (units.every((unit) => unit >= 0x20 && unit < 0x7f && unit != 0x3b)) {
      return value;
    }
    throw FormatException('Invalid attribute of a cookie', value);
  }

  @override
  DateTime? expires;
  @override
  int? maxAge;
  @override
  bool secure = false;
  @override
  bool httpOnly = true;
  @override
  SameSite? sameSite;

  @override
  String toString() => [
    '$name=$value',
    if (expires case final date?) 'Expires=${HttpDate.format(date)}',
    if (maxAge case final seconds?) 'Max-Age=$seconds',
    if (domain case final domain?) 'Domain=$domain',
    if (path case final path?) 'Path=$path',
    if (secure) 'Secure',
    if (httpOnly) 'HttpOnly',
    if (sameSite case final site?) '$site',
  ].join('; ');

  /// Reads the date of a cookie, in which only the order of the parts counts.
  /// [RFC 6265, 5.1.1](https://www.rfc-editor.org/rfc/rfc6265#section-5.1.1)
  static DateTime? _parseDate(String date) {
    List<int>? time;
    int? day, month, year;
    for (final token in _cookieTokens(date)) {
      final number = _leadingDigits(token);
      final clock = time == null ? _cookieTime(token) : null;
      if (clock != null) {
        time = clock;
      } else if (day == null && number != null && number.$2 <= 2) {
        day = number.$1;
      } else if (month == null && _cookieMonth(token) != null) {
        month = _cookieMonth(token);
      } else if (year == null &&
          number != null &&
          number.$2 >= 2 &&
          number.$2 <= 4) {
        year = switch (number.$1) {
          < 70 => number.$1 + 2000,
          < 100 => number.$1 + 1900,
          final full => full,
        };
      }
    }
    if (time == null || day == null || month == null || year == null) {
      return null;
    }
    if (year < 1601) return null;
    return HttpDate._checkedDate(year, month, day, time[0], time[1], time[2]);
  }

  /// What stands between the delimiters of the RFC.
  static List<String> _cookieTokens(String date) {
    final tokens = <String>[];
    var start = 0;
    for (var i = 0; i <= date.length; i++) {
      if (i < date.length) {
        final unit = date.codeUnitAt(i);
        final isDelimiter =
            unit == 9 ||
            unit >= 0x20 && unit <= 0x2f ||
            unit >= 0x3b && unit <= 0x40 ||
            unit >= 0x5b && unit <= 0x60 ||
            unit >= 0x7b && unit <= 0x7e;
        if (!isDelimiter) continue;
      }
      if (i > start) tokens.add(date.substring(start, i));
      start = i + 1;
    }
    return tokens;
  }

  /// The number that [text] starts with, and how many digits it has.
  static (int, int)? _leadingDigits(String text) {
    var end = 0;
    while (end < text.length && text.codeUnitAt(end) ^ 0x30 <= 9) {
      end++;
    }
    final number = HttpDate._digits(text.substring(0, end));
    return number == null ? null : (number, end);
  }

  static List<int>? _cookieTime(String token) {
    final parts = token.split(':');
    if (parts.length != 3) return null;
    final numbers = [
      HttpDate._digits(parts[0]),
      HttpDate._digits(parts[1]),
      _leadingDigits(parts[2])?.$1,
    ];
    return numbers.contains(null) ? null : numbers.cast();
  }

  static int? _cookieMonth(String token) {
    if (token.length < 3) return null;
    final name = token.substring(0, 3).toLowerCase();
    final place = HttpDate._months.toLowerCase().indexOf(name);
    return place < 0 || place % 3 != 0 ? null : place ~/ 3 + 1;
  }
}
