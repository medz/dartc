part of 'io.dart';

abstract interface class HttpHeaders() {
  static const acceptHeader = 'accept';
  static const acceptCharsetHeader = 'accept-charset';
  static const acceptEncodingHeader = 'accept-encoding';
  static const acceptLanguageHeader = 'accept-language';
  static const acceptRangesHeader = 'accept-ranges';
  static const accessControlAllowCredentialsHeader =
      'access-control-allow-credentials';
  static const accessControlAllowHeadersHeader = 'access-control-allow-headers';
  static const accessControlAllowMethodsHeader = 'access-control-allow-methods';
  static const accessControlAllowOriginHeader = 'access-control-allow-origin';
  static const accessControlExposeHeadersHeader =
      'access-control-expose-headers';
  static const accessControlMaxAgeHeader = 'access-control-max-age';
  static const accessControlRequestHeadersHeader =
      'access-control-request-headers';
  static const accessControlRequestMethodHeader =
      'access-control-request-method';
  static const ageHeader = 'age';
  static const allowHeader = 'allow';
  static const authorizationHeader = 'authorization';
  static const cacheControlHeader = 'cache-control';
  static const connectionHeader = 'connection';
  static const contentEncodingHeader = 'content-encoding';
  static const contentLanguageHeader = 'content-language';
  static const contentLengthHeader = 'content-length';
  static const contentLocationHeader = 'content-location';
  static const contentMD5Header = 'content-md5';
  static const contentRangeHeader = 'content-range';
  static const contentTypeHeader = 'content-type';
  static const dateHeader = 'date';
  static const etagHeader = 'etag';
  static const expectHeader = 'expect';
  static const expiresHeader = 'expires';
  static const fromHeader = 'from';
  static const hostHeader = 'host';
  static const ifMatchHeader = 'if-match';
  static const ifModifiedSinceHeader = 'if-modified-since';
  static const ifNoneMatchHeader = 'if-none-match';
  static const ifRangeHeader = 'if-range';
  static const ifUnmodifiedSinceHeader = 'if-unmodified-since';
  static const lastModifiedHeader = 'last-modified';
  static const locationHeader = 'location';
  static const maxForwardsHeader = 'max-forwards';
  static const pragmaHeader = 'pragma';
  static const proxyAuthenticateHeader = 'proxy-authenticate';
  static const proxyAuthorizationHeader = 'proxy-authorization';
  static const rangeHeader = 'range';
  static const refererHeader = 'referer';
  static const retryAfterHeader = 'retry-after';
  static const serverHeader = 'server';
  static const teHeader = 'te';
  static const trailerHeader = 'trailer';
  static const transferEncodingHeader = 'transfer-encoding';
  static const upgradeHeader = 'upgrade';
  static const userAgentHeader = 'user-agent';
  static const varyHeader = 'vary';
  static const viaHeader = 'via';
  static const warningHeader = 'warning';
  static const wwwAuthenticateHeader = 'www-authenticate';
  static const contentDisposition = 'content-disposition';
  static const cookieHeader = 'cookie';
  static const setCookieHeader = 'set-cookie';
  static const generalHeaders = [
    cacheControlHeader,
    connectionHeader,
    dateHeader,
    pragmaHeader,
    trailerHeader,
    transferEncodingHeader,
    upgradeHeader,
    viaHeader,
    warningHeader,
  ];
  static const entityHeaders = [
    allowHeader,
    contentEncodingHeader,
    contentLanguageHeader,
    contentLengthHeader,
    contentLocationHeader,
    contentMD5Header,
    contentRangeHeader,
    contentTypeHeader,
    expiresHeader,
    lastModifiedHeader,
  ];
  static const responseHeaders = [
    acceptRangesHeader,
    ageHeader,
    etagHeader,
    locationHeader,
    proxyAuthenticateHeader,
    retryAfterHeader,
    serverHeader,
    varyHeader,
    wwwAuthenticateHeader,
    contentDisposition,
  ];
  static const requestHeaders = [
    acceptHeader,
    acceptCharsetHeader,
    acceptEncodingHeader,
    acceptLanguageHeader,
    authorizationHeader,
    expectHeader,
    fromHeader,
    hostHeader,
    ifMatchHeader,
    ifModifiedSinceHeader,
    ifNoneMatchHeader,
    ifRangeHeader,
    ifUnmodifiedSinceHeader,
    maxForwardsHeader,
    proxyAuthorizationHeader,
    rangeHeader,
    refererHeader,
    teHeader,
    userAgentHeader,
  ];
  abstract DateTime? date;
  abstract DateTime? expires;
  abstract DateTime? ifModifiedSince;
  abstract String? host;
  abstract int? port;
  abstract ContentType? contentType;
  abstract int contentLength;
  abstract bool persistentConnection;
  abstract bool chunkedTransferEncoding;
  List<String>? operator [](String name);
  String? value(String name);
  void add(String name, Object value, {bool preserveHeaderCase = false});
  void set(String name, Object value, {bool preserveHeaderCase = false});
  void remove(String name, Object value);
  void removeAll(String name);
  void forEach(void Function(String name, List<String> values) action);
  void noFolding(String name);
  void clear();
}

abstract interface class HeaderValue {
  factory([String value = '', Map<String, String?> parameters = const {}]) =>
      _HeaderValue(value, parameters);
  static HeaderValue parse(
    String value, {
    String parameterSeparator = ';',
    String? valueSeparator,
    bool preserveBackslash = false,
  }) {
    final (text, parameters) = _ValueParser(
      value,
      parameterSeparator,
      valueSeparator,
      preserveBackslash,
    ).read();
    return _HeaderValue(text, parameters);
  }

  String get value;
  Map<String, String?> get parameters;
  @override
  String toString();
}

abstract interface class ContentType implements HeaderValue {
  static final text = ContentType('text', 'plain', charset: 'utf-8');
  static final html = ContentType('text', 'html', charset: 'utf-8');
  static final json = ContentType('application', 'json', charset: 'utf-8');
  static final binary = ContentType('application', 'octet-stream');
  factory(
    String primaryType,
    String subType, {
    String? charset,
    Map<String, String?> parameters = const {},
  }) => _ContentType(
    primaryType,
    subType,
    _ContentType._lowered(parameters, charset),
  );
  static ContentType parse(String value) => _ContentType.read(value);
  String get mimeType;
  String get primaryType;
  String get subType;
  String? get charset;
}

/// Whether a cookie goes along with requests from other sites.
final class const SameSite._(final String name) {
  static const lax = SameSite._('Lax');
  static const strict = SameSite._('Strict');
  static const none = SameSite._('None');

  static const List<SameSite> values = [lax, strict, none];

  @override
  String toString() => 'SameSite=$name';
}

abstract interface class Cookie {
  abstract String name;
  abstract String value;
  abstract DateTime? expires;
  abstract int? maxAge;
  abstract String? domain;
  abstract String? path;
  abstract bool secure;
  abstract bool httpOnly;
  abstract SameSite? sameSite;
  factory(String name, String value) = _Cookie;
  factory fromSetCookieValue(String value) = _Cookie.read;
  @override
  String toString();
}
