part of 'io.dart';

/// Replaces the HTTP client, such as in tests. What a subclass does not
/// override is as without it.
abstract class HttpOverrides() {
  static final _key = Object();
  static HttpOverrides? _global;

  static HttpOverrides? get current =>
      Zone.current[_key] as HttpOverrides? ?? _global;

  /// The overrides in zones that have none themselves.
  static set global(HttpOverrides? overrides) => _global = overrides;

  /// Runs [body] in a zone with the functions given in place of ours.
  static R runZoned<R>(
    R Function() body, {
    HttpClient Function(SecurityContext?)? createHttpClient,
    String Function(Uri uri, Map<String, String>? environment)?
    findProxyFromEnvironment,
  }) => runWithHttpOverrides(
    body,
    _GivenHttpOverrides(current, createHttpClient, findProxyFromEnvironment),
  );

  /// Runs [body] in a zone with [overrides].
  static R runWithHttpOverrides<R>(
    R Function() body,
    HttpOverrides overrides,
  ) => Zone.current.fork(zoneValues: {_key: overrides}).run(body);

  HttpClient createHttpClient(SecurityContext? context) => _HttpClient(context);

  String findProxyFromEnvironment(Uri url, Map<String, String>? environment) =>
      _findProxy(url, environment);
}

/// Functions in place of ours, or of those around.
final class _GivenHttpOverrides(
  final HttpOverrides? _outer,
  final HttpClient Function(SecurityContext?)? _createHttpClient,
  final String Function(Uri, Map<String, String>?)? _findProxyFromEnvironment,
) extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      (_createHttpClient ?? _outer?.createHttpClient ?? super.createHttpClient)(
        context,
      );

  @override
  String findProxyFromEnvironment(Uri url, Map<String, String>? environment) =>
      (_findProxyFromEnvironment ??
      _outer?.findProxyFromEnvironment ??
      super.findProxyFromEnvironment)(url, environment);
}
