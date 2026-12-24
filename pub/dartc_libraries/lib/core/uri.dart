part of 'core.dart';

/// A URI or a relative reference as in RFC 3986, in its normal form: scheme and
/// host are in lower case, the default port of the scheme is left out, only the
/// characters that need it are escaped, and the path has neither `.` segments
/// nor a `..` that follows another segment.
abstract interface class Uri {
  /// The URI of the current directory.
  static Uri get base => switch (readCurrentDirectory()) {
    final directory? => Uri.directory(directory),
    null => throw UnsupportedError('The current directory cannot be read'),
  };

  /// Escapes what a component cannot hold. [pathSegments] and
  /// [queryParameters] hold text without escapes.
  factory Uri({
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
    scheme: _scheme(scheme ?? ''),
    userInfo: _component(userInfo ?? '', _UriSet.userInfo),
    host: host == null ? null : _constructedHost(host),
    port: port?.toString(),
    path: _path(path, pathSegments) ?? '',
    query: query == '' && queryParameters == null
        ? null
        : _query(query, queryParameters),
    fragment: fragment == null ? null : _component(fragment, _UriSet.query),
  );

  factory Uri.http(
    String authority, [
    String unencodedPath,
    Map<String, dynamic /*String?|Iterable<String>*/>? queryParameters,
  ]) = _Uri.http;

  factory Uri.https(
    String authority, [
    String unencodedPath,
    Map<String, dynamic>? queryParameters,
  ]) = _Uri.https;

  factory Uri.file(String path, {bool? windows}) =>
      windows ?? isWindows ? _windowsFileUri(path) : _fileUri(path);

  /// As [Uri.file] with a slash at the end.
  factory Uri.directory(String path, {bool? windows}) {
    final forWindows = windows ?? isWindows;
    final ends = path.isEmpty || path.endsWith('/');
    return Uri.file(
      ends || forWindows && path.endsWith(r'\')
          ? path
          : path + (forWindows ? r'\' : '/'),
      windows: windows,
    );
  }

  factory Uri.dataFromString(
    String content, {
    String? mimeType,
    Encoding? encoding,
    Map<String, String>? parameters,
    bool base64 = false,
  }) => UriData.fromString(
    content,
    mimeType: mimeType,
    encoding: encoding,
    parameters: parameters,
    base64: base64,
  ).uri;

  factory Uri.dataFromBytes(
    List<int> bytes, {
    String mimeType = "application/octet-stream",
    Map<String, String>? parameters,
    bool percentEncoded = false,
  }) => UriData.fromBytes(
    bytes,
    mimeType: mimeType,
    parameters: parameters,
    percentEncoded: percentEncoded,
  ).uri;

  String get scheme;
  String get authority;
  String get userInfo;

  /// The host without the brackets of an IPv6 address.
  String get host;

  /// The port, or the default one of the scheme.
  int get port;
  String get path;
  String get query;
  String get fragment;

  /// The segments of the path without escapes, in an unmodifiable list.
  List<String> get pathSegments;

  /// The parameters of the query without escapes, in an unmodifiable map.
  Map<String, String> get queryParameters;
  Map<String, List<String>> get queryParametersAll;

  /// Whether there is a scheme and no fragment.
  bool get isAbsolute;
  bool get hasScheme => scheme.isNotEmpty;
  bool get hasAuthority;
  bool get hasPort;
  bool get hasQuery;
  bool get hasFragment;
  bool get hasEmptyPath;
  bool get hasAbsolutePath;

  /// The scheme, host and port. Only for http and https.
  String get origin;
  bool isScheme(String scheme);
  String toFilePath({bool? windows});

  /// What a `data:` URI holds, or null.
  UriData? get data;
  int get hashCode;
  bool operator ==(Object other);
  String toString();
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
  });
  Uri removeFragment();
  Uri resolve(String reference);

  /// What [reference] means at this URI by section 5.2 of RFC 3986. A relative
  /// path keeps the `..` at its start.
  Uri resolveUri(Uri reference);
  Uri normalizePath();

  static Uri parse(String uri, [int start = 0, int? end]) => _UriParser(
    uri,
    RangeError.checkValidRange(start, end, uri.length),
  ).parse(start);

  static Uri? tryParse(String uri, [int start = 0, int? end]) {
    final last = RangeError.checkValidRange(start, end, uri.length);
    try {
      return _UriParser(uri, last).parse(start);
    } on FormatException {
      return null;
    }
  }

  static String encodeComponent(String component) =>
      _escaped(component, _UriSet.component);

  /// Encodes [component] for a form, with `+` for a space.
  static String encodeQueryComponent(
    String component, {
    Encoding encoding = utf8,
  }) =>
      _UriSet.unreserved.endIn(component, 0, component.length) ==
          component.length
      ? component
      : _escapedBytes(encoding.encode(component), _UriSet.unreserved, true);

  static String decodeComponent(String encodedComponent) =>
      _unescaped(encodedComponent, utf8, false);

  static String decodeQueryComponent(
    String encodedComponent, {
    Encoding encoding = utf8,
  }) => _unescaped(encodedComponent, encoding, true);

  static String encodeFull(String uri) => _escaped(uri, _UriSet.full);

  static String decodeFull(String uri) => _unescaped(uri, utf8, false);

  static Map<String, String> splitQueryString(
    String query, {
    Encoding encoding = utf8,
  }) {
    final result = <String, String>{};
    _forEachParameter(query, encoding, (key, value) => result[key] = value);
    return result;
  }

  static List<int> parseIPv4Address(String host, [int start = 0, int? end]) {
    final result = Uint8List(4);
    final last = RangeError.checkValidRange(start, end, host.length);
    _readIPv4(host, start, last, result, 0);
    return result;
  }

  static List<int> parseIPv6Address(String host, [int start = 0, int? end]) =>
      _readIPv6(
        host,
        start,
        RangeError.checkValidRange(start, end, host.length),
      );
}
