part of 'core.dart';

abstract interface class Uri {
  external static Uri get base;
  external factory Uri({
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
  external factory Uri.http(
    String authority, [
    String unencodedPath,
    Map<String, dynamic /*String?|Iterable<String>*/>? queryParameters,
  ]);
  external factory Uri.https(
    String authority, [
    String unencodedPath,
    Map<String, dynamic>? queryParameters,
  ]);
  external factory Uri.file(String path, {bool? windows});
  external factory Uri.directory(String path, {bool? windows});
  external factory Uri.dataFromString(
    String content, {
    String? mimeType,
    Encoding? encoding,
    Map<String, String>? parameters,
    bool base64 = false,
  });
  external factory Uri.dataFromBytes(
    List<int> bytes, {
    String mimeType = "application/octet-stream",
    Map<String, String>? parameters,
    bool percentEncoded = false,
  });
  String get scheme;
  String get authority;
  String get userInfo;
  String get host;
  int get port;
  String get path;
  String get query;
  String get fragment;
  List<String> get pathSegments;
  Map<String, String> get queryParameters;
  Map<String, List<String>> get queryParametersAll;
  bool get isAbsolute;
  external bool get hasScheme;
  bool get hasAuthority;
  bool get hasPort;
  bool get hasQuery;
  bool get hasFragment;
  bool get hasEmptyPath;
  bool get hasAbsolutePath;
  String get origin;
  bool isScheme(String scheme);
  String toFilePath({bool? windows});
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
  Uri resolveUri(Uri reference);
  Uri normalizePath();
  external static Uri parse(String uri, [int start = 0, int? end]);
  external static Uri? tryParse(String uri, [int start = 0, int? end]);
  external static String encodeComponent(String component);
  external static String encodeQueryComponent(
    String component, {
    Encoding encoding = utf8,
  });
  external static String decodeComponent(String encodedComponent);
  external static String decodeQueryComponent(
    String encodedComponent, {
    Encoding encoding = utf8,
  });
  external static String encodeFull(String uri);
  external static String decodeFull(String uri);
  external static Map<String, String> splitQueryString(
    String query, {
    Encoding encoding = utf8,
  });
  external static List<int> parseIPv4Address(
    String host, [
    int start = 0,
    int? end,
  ]);
  external static List<int> parseIPv6Address(
    String host, [
    int start = 0,
    int? end,
  ]);
}

final class UriData {
  external factory UriData._();
  external factory UriData.fromString(
    String content, {
    String? mimeType,
    Encoding? encoding,
    Map<String, String>? parameters,
    bool base64 = false,
  });
  external factory UriData.fromBytes(
    List<int> bytes, {
    String mimeType = "application/octet-stream",
    Map<String, String>? parameters,
    bool percentEncoded = false,
  });
  external factory UriData.fromUri(Uri uri);
  external static UriData parse(String uri);
  external Uri get uri;
  external String get mimeType;
  external bool isMimeType(String mimeType);
  external String get charset;
  external bool isCharset(String charset);
  external bool isEncoding(Encoding encoding);
  external bool get isBase64;
  external String get contentText;
  external Uint8List contentAsBytes();
  external String contentAsString({Encoding? encoding});
  external Map<String, String> get parameters;
  external String toString();
}
