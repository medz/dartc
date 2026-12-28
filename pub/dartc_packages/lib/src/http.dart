import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'connection.dart';
import 'pubspec.dart';

/// What a server answered.
typedef Answer = ({int status, String? location, Uint8List body});

/// Asks servers for files, one after the other, over connections that it keeps.
/// [HTTP/1.1](https://www.rfc-editor.org/rfc/rfc9112)
final class Client(final Map<String, String> _environment) {
  final _open = <String, Connection>{};

  void close() {
    for (final connection in _open.values) {
      connection.close();
    }
  }

  /// What a server answers about [uri], or about where that sends to.
  Future<Answer> get(Uri uri, {required String accept}) async {
    var at = uri;
    for (var i = 0; i < 6; i++) {
      final answer = await _ask(at, accept);
      final location = answer.location;
      final sendsOn = const {301, 302, 303, 307, 308}.contains(answer.status);
      if (!sendsOn || location == null) return answer;
      final next = at.resolve(location);
      if (at.isScheme('https') && !next.isScheme('https')) {
        throw HttpException('$at sends to $next, which is not secure');
      }
      at = next;
    }
    throw HttpException('$uri sends to too many others');
  }

  Future<Answer> _ask(Uri uri, String accept) async {
    // A proxy reads itself where to ask, unless it only passes bytes on.
    // [RFC 9112, 3.2.2](https://www.rfc-editor.org/rfc/rfc9112#section-3.2.2)
    final proxy = uri.isScheme('https') ? null : _proxyOf(uri);
    final path =
        '${proxy == null ? '' : 'http://${_authority(uri)}'}'
        '${uri.path.isEmpty ? '/' : uri.path}'
        '${uri.hasQuery ? '?${uri.query}' : ''}';
    final request = ascii.encode(
      'GET $path HTTP/1.1\r\nHost: ${_authority(uri)}\r\n'
      'User-Agent: dartc\r\nAccept: $accept\r\n${_loginOf(proxy)}\r\n',
    );
    final key = '${uri.scheme}://${_authority(uri)}';
    final kept = _open.remove(key);
    if (kept != null) {
      try {
        return await _over(kept, request, key);
      } on SocketException {
        // The server may have ended it in the meantime.
      }
    }
    return _over(await _connect(uri), request, key);
  }

  Future<Answer> _over(
    Connection connection,
    Uint8List request,
    String key,
  ) async {
    var stays = false;
    try {
      connection.send(request);
      final Answer answer;
      (answer, stays) = await _Reader(connection).answer();
      return answer;
    } finally {
      stays ? _open[key] = connection : connection.close();
    }
  }

  Future<Connection> _connect(Uri uri) async {
    final proxy = _proxyOf(uri);
    final isSecure = uri.isScheme('https');
    final connection = Connection.to(
      proxy?.host ?? uri.host,
      proxy == null ? uri.port : proxy.port,
    );
    try {
      if (proxy != null && isSecure) {
        final to = '${_hostOf(uri)}:${uri.port}';
        connection.send(
          ascii.encode(
            'CONNECT $to HTTP/1.1\r\nHost: $to\r\n${_loginOf(proxy)}\r\n',
          ),
        );
        final (status, _) = await _Reader(connection).head();
        if (status != 200) {
          throw HttpException('The proxy answers with $status');
        }
      }
      if (isSecure) await connection.secure(uri.host);
      return connection;
    } on Object {
      connection.close();
      rethrow;
    }
  }

  static String _loginOf(Uri? proxy) {
    if (proxy == null || proxy.userInfo.isEmpty) return '';
    final login = utf8.encode(Uri.decodeComponent(proxy.userInfo));
    return 'Proxy-Authorization: Basic ${base64.encode(login)}\r\n';
  }

  static String _authority(Uri uri) =>
      uri.hasPort ? '${_hostOf(uri)}:${uri.port}' : _hostOf(uri);

  static String _hostOf(Uri uri) =>
      uri.host.contains(':') ? '[${uri.host}]' : uri.host;

  /// The proxy that the environment names for [uri], as for curl.
  Uri? _proxyOf(Uri uri) {
    String? named(String name) =>
        switch (_environment[name] ?? _environment[name.toUpperCase()]) {
          null || '' => null,
          final value => value,
        };
    final proxy = named('${uri.scheme}_proxy') ?? named('all_proxy');
    if (proxy == null) return null;
    for (final part in (named('no_proxy') ?? '').split(',')) {
      var name = part.trim();
      if (name == '*') return null;
      if (name.startsWith('.')) name = name.substring(1);
      if (name.isNotEmpty &&
          (uri.host == name || uri.host.endsWith('.$name'))) {
        return null;
      }
    }
    final to = Uri.parse(proxy.contains('://') ? proxy : 'http://$proxy');
    if (!to.isScheme('http')) {
      throw PackageFailure('Not supported yet: a proxy with ${to.scheme}.');
    }
    return to;
  }
}

/// The longest head of an answer, and the longest line of one.
const _longest = 1 << 16;

final class _Reader(final Connection _connection) {
  var _bytes = Uint8List(0);
  var _at = 0;

  Future<bool> _more() async {
    final next = await _connection.next();
    if (next == null) return false;
    _bytes = _at == _bytes.length
        ? next
        : (BytesBuilder(copy: false)
                ..add(Uint8List.sublistView(_bytes, _at))
                ..add(next))
              .takeBytes();
    _at = 0;
    return true;
  }

  static const _cut = HttpException('The connection ended too early');

  Future<String> _line() async {
    while (true) {
      final end = _bytes.indexOf(0x0a, _at);
      if (end >= 0) {
        final line = latin1.decode(Uint8List.sublistView(_bytes, _at, end));
        _at = end + 1;
        return line.endsWith('\r') ? line.substring(0, line.length - 1) : line;
      }
      if (_bytes.length - _at > _longest) {
        throw const HttpException('The answer has too long a line');
      }
      if (!await _more()) throw _cut;
    }
  }

  /// The status, and the fields by their names in lower case.
  Future<(int, Map<String, String>)> head() async {
    while (true) {
      final first = await _line();
      final status = first.startsWith('HTTP/1.') && first.length >= 12
          ? int.tryParse(first.substring(9, 12))
          : null;
      if (status == null) throw const HttpException('That is no HTTP/1.1');
      final fields = <String, String>{};
      var length = 0;
      while (true) {
        final line = await _line();
        if (line.isEmpty) break;
        final colon = line.indexOf(':');
        length += line.length;
        if (colon < 1 || length > _longest) {
          throw const HttpException('The answer has a damaged head');
        }
        fields[line.substring(0, colon).toLowerCase()] = line
            .substring(colon + 1)
            .trim();
      }
      if (status >= 200) return (status, fields);
    }
  }

  Future<(Answer, bool)> answer() async {
    final (status, fields) = await head();
    var stays = fields['connection']?.toLowerCase() != 'close';
    final body = BytesBuilder(copy: false);
    if (fields['transfer-encoding'] case final coding?) {
      if (coding.toLowerCase() != 'chunked') {
        throw HttpException('The answer is coded as $coding');
      }
      while (true) {
        final size = int.tryParse((await _line()).split(';').first, radix: 16);
        if (size == null || size < 0) {
          throw const HttpException('The answer has a damaged part');
        }
        if (size == 0) break;
        await _take(size, body);
        await _line();
      }
      while ((await _line()).isNotEmpty) {}
    } else if (fields['content-length'] case final text?) {
      final length = int.tryParse(text);
      if (length == null || length < 0) {
        throw const HttpException('The answer has a damaged length');
      }
      await _take(length, body);
    } else if (status != 204 && status != 304) {
      stays = false;
      do {
        body.add(Uint8List.sublistView(_bytes, _at));
        _at = _bytes.length;
      } while (await _more());
    }
    return (
      (status: status, location: fields['location'], body: body.takeBytes()),
      stays && _at == _bytes.length,
    );
  }

  Future<void> _take(int length, BytesBuilder to) async {
    while (length > 0) {
      if (_at == _bytes.length && !await _more()) throw _cut;
      final rest = _bytes.length - _at, count = rest < length ? rest : length;
      to.add(Uint8List.sublistView(_bytes, _at, _at + count));
      _at += count;
      length -= count;
    }
  }
}
