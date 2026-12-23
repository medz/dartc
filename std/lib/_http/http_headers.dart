// Copyright (c) 2013, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of "dart:_http";

class _HttpHeaders implements HttpHeaders {

  // The original header names keyed by the lowercase header names.

  final String protocolVersion;

   // Are the headers currently mutable?










  _HttpHeaders(
    this.protocolVersion, {
    int defaultPortForScheme = HttpClient.defaultHttpPort,
    _HttpHeaders? initialHeaders,
  })
 ;














  external List<String>? operator [](String name) ;

  external String? value(String name) ;










  external void add(String name, Object value, {bool preserveHeaderCase = false}) ;





















  external void set(String name, Object value, {bool preserveHeaderCase = false}) ;
















  external void remove(String name, Object value) ;
















  external void removeAll(String name) ;






  external void forEach(void Function(String name, List<String> values) action) ;






  external void noFolding(String name) ;




  external bool get persistentConnection ;

  external void set persistentConnection(bool persistentConnection) ;

























  external int get contentLength ;

  external void set contentLength(int contentLength) ;






















  external bool get chunkedTransferEncoding ;

  external void set chunkedTransferEncoding(bool chunkedTransferEncoding) ;





















  external String? get host ;

  external void set host(String? host) ;





  external int? get port ;

  external void set port(int? port) ;





  external DateTime? get ifModifiedSince ;








  external void set ifModifiedSince(DateTime? ifModifiedSince) ;










  external DateTime? get date ;








  external void set date(DateTime? date) ;










  external DateTime? get expires ;








  external void set expires(DateTime? expires) ;










  external ContentType? get contentType ;








  external void set contentType(ContentType? contentType) ;








  external void clear() ;









  // [name] must be a lower-case version of the name.























































































































































































































































  external String toString() ;






























































































  // Returns negative if valid, positive position of an error if not.









  // Returns negative if valid, positive position of an error if not.






































}

class _ParserState {
  final String source;
  int index ;

  _ParserState(this.source);
}

class _ParameterParser {
  final int parameterSeparator;
  final int valueSeparator;
  final bool preserveBackslash;
  final bool toLowerCaseCharset;

  _ParameterParser({
    required int this.parameterSeparator,
    this.valueSeparator = _CharCode.NONE,
    this.preserveBackslash = false,
    this.toLowerCaseCharset = false,
  });

  external ({String value, Map<String, String?> parameters}) parse(String source) ;















  external String parseValue(_ParserState s) ;















  external bool maybeExpect(_ParserState s, codeUnit) ;







  external void expect(_ParserState s, codeUnit) ;





  external String parseParameterName(_ParserState s) ;
















  external String parseParameterValue(_ParserState s) ;

















































  external Map<String, String?> parseParameters(_ParserState s) ;






























}

@pragma('vm:deeply-immutable')
final class _HeaderValue implements HeaderValue {

  final Map<String, String?> parameters;

  external _HeaderValue(String value, Map<String, String?> parameters);

  factory _HeaderValue.parse(
    String value, {
    required int parameterSeparator,
    int valueSeparator = _CharCode.NONE,
    bool preserveBackslash = false,
  }) ;








  external String get value ;


















  external String toString() ;



























}

@pragma('vm:deeply-immutable')
final class _ContentType extends _HeaderValue implements ContentType {
  final String _primaryType;
  final String _subType;

  _ContentType(
    this._primaryType,
    this._subType,
    String? charset,
    Map<String, String?> parameters,
  ) ;

  _ContentType._(
    this._primaryType,
    this._subType,
    String value,
    Map<String, String?> parameters,
  ) ;




















  factory _ContentType.parse(String source) ;






















  external String get mimeType ;

  external String get primaryType ;

  external String get subType ;

  external String? get charset ;
}

class _Cookie implements Cookie {


  DateTime? expires;
  int? maxAge;
  String? domain;

  bool httpOnly ;
  bool secure ;
  SameSite? sameSite;

  _Cookie(String name, String value)


;

  external String get name ;
  external String get value ;

  external String? get path ;

  external set path(String? newPath) ;




  external set name(String newName) ;




  external set value(String newValue) ;




  _Cookie.fromSetCookieValue(String value)  ;




  // Parse a 'set-cookie-string' value according to the rules in RFC 6265,
  // and update this cookie with the result.
  //
  // Is more permissive about whitespace than the grammar,
  // by allowing spaces or horizontal tabs around any `;` or `=`.
  // Is case-insensitive about attribute names and known values.
  //
  //  set-cookie-header = "Set-Cookie:" SP set-cookie-string
  //  set-cookie-string = cookie-pair *( ";" SP cookie-av )
  //  cookie-pair       = cookie-name "=" cookie-value
  //  cookie-name       = token
  //  cookie-value      = *cookie-octet / ( DQUOTE *cookie-octet DQUOTE )
  //  cookie-octet      = %x21 / %x23-2B / %x2D-3A / %x3C-5B / %x5D-7E
  //                        ; US-ASCII characters excluding CTLs,
  //                        ; whitespace DQUOTE, comma, semicolon,
  //                        ; and backslash
  //  token             = <token, defined in [RFC2616], Section 2.2>
  //
  //  cookie-av         = expires-av / max-age-av / domain-av /
  //                      path-av / secure-av / httponly-av /
  //                      extension-av
  //  expires-av        = "Expires=" sane-cookie-date
  //  sane-cookie-date  = <rfc1123-date, defined in [RFC2616], Section 3.3.1>
  //  max-age-av        = "Max-Age=" non-zero-digit *DIGIT
  //                        ; In practice, both expires-av and max-age-av
  //                        ; are limited to dates representable by the
  //                        ; user agent.
  //  non-zero-digit    = %x31-39
  //                        ; digits 1 through 9
  //  domain-av         = "Domain=" domain-value
  //  domain-value      = <subdomain>
  //                        ; defined in [RFC1034], Section 3.5, as
  //                        ; enhanced by [RFC1123], Section 2.1
  //  path-av           = "Path=" path-value
  //  path-value        = <any CHAR except CTLs or ";">
  //  secure-av         = "Secure"
  //  httponly-av       = "HttpOnly"
  //  extension-av      = <any CHAR except CTLs or ";">

































































































































  external String toString() ;




































































































































}













































