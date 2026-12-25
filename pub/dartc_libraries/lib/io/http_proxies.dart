part of 'io.dart';

/// Somebody who passes requests on, and what it knows us by.
typedef _Proxy = ({String host, int port, String? user});

/// The proxies that [configuration] names in turn, null for none.
List<_Proxy?> _proxiesOf(String configuration) {
  Never fail() =>
      throw HttpException('Invalid proxy configuration $configuration');
  final proxies = [
    for (final part in configuration.split(';'))
      if (part.trim() case final entry when entry.isNotEmpty)
        entry == 'DIRECT'
            ? null
            : entry.startsWith('PROXY ')
            ? _proxyOf(entry.substring(6).trim(), null)
            : fail(),
  ];
  return proxies.isEmpty ? fail() : proxies;
}

/// Reads `user:password@host:port`, with [defaultPort] if there is no port.
_Proxy _proxyOf(String text, int? defaultPort) {
  final at = text.lastIndexOf('@');
  final place = text.substring(at + 1);
  final colon = place.indexOf(':', place.indexOf(']') + 1);
  final port = colon < 0
      ? defaultPort
      : _HttpConnection._number(place.substring(colon + 1));
  final host = colon < 0 ? place : place.substring(0, colon);
  if (host.isEmpty || port == null || port > 0xffff) {
    throw HttpException('Invalid proxy $text');
  }
  return (
    host: host.startsWith('[') ? host.substring(1, host.length - 1) : host,
    port: port,
    user: at < 0 ? null : text.substring(0, at),
  );
}

/// The configuration for [url] from [environment] or that of the process.
String _findProxy(Uri url, Map<String, String>? environment) {
  final variables = environment ?? Platform.environment;
  String? variable(String name) =>
      [variables[name], variables[name.toUpperCase()]]
          .whereType<String>()
          .map((text) => text.trim())
          .where((text) => text.isNotEmpty)
          .firstOrNull;

  final named = variable('${url.scheme}_proxy');
  if (named == null) return 'DIRECT';
  for (final part in variable('no_proxy')?.split(',') ?? const <String>[]) {
    final suffix = part.trim().replaceAll('[', '').replaceAll(']', '');
    if (suffix.isEmpty) continue;
    if (suffix == '*' || url.host.endsWith(suffix)) return 'DIRECT';
  }
  // A scheme of small letters, and a slash at the end, are no part of it.
  final scheme = named.indexOf('://');
  final isScheme =
      scheme > 0 &&
      named.substring(0, scheme).codeUnits.every((u) => u >= 0x61 && u <= 0x7a);
  var place = isScheme ? named.substring(scheme + 3) : named;
  if (place.endsWith('/')) place = place.substring(0, place.length - 1);
  final (:host, :port, :user) = _proxyOf(place, 1080);
  return 'PROXY ${user == null ? '' : '$user@'}'
      '${host.contains(':') ? '[$host]' : host}:$port';
}
