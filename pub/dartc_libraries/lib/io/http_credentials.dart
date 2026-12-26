part of 'io.dart';

/// What a server or proxy asks for.
/// [RFC 9110, 11](https://www.rfc-editor.org/rfc/rfc9110#section-11)
final class _Challenge(
  final String scheme,
  final Map<String, String?> _parameters,
) {
  static const _schemes = ['Basic', 'Bearer', 'Digest'];

  /// The first of [values] that there is an answer to, if one has credentials.
  static _Challenge? among(List<String> values) {
    for (final text in values) {
      final (name, parameters) = _ValueParser(text, ',', null, false).read();
      for (final scheme in _schemes) {
        if (scheme.toLowerCase() != name.toLowerCase()) continue;
        final challenge = _Challenge(scheme, parameters);
        if (scheme != 'Digest' || challenge._isDigest) return challenge;
      }
    }
    return null;
  }

  String? get realm => _parameters['realm'];
  String? get _nonce => _parameters['nonce'];
  bool get isStale => _parameters['stale']?.toLowerCase() == 'true';

  /// Whether it asks for a digest that this client makes.
  bool get _isDigest {
    final algorithm = _parameters['algorithm'];
    final qualities = _parameters['qop']?.split(',');
    return _nonce != null &&
        (algorithm == null || algorithm.toUpperCase() == 'MD5') &&
        (qualities == null || qualities.any((part) => part.trim() == 'auth'));
  }

  /// How many answers it got.
  var _uses = 0;
}

abstract final class _Credentials() implements HttpClientCredentials {
  String get _scheme;

  /// The header that answers [challenge], if that is possible.
  String? _answer(
    String realm,
    _Challenge? challenge,
    String method,
    String target,
  );
}

/// [RFC 7617](https://www.rfc-editor.org/rfc/rfc7617)
final class _BasicCredentials(final String _user, final String _password)
    extends _Credentials
    implements HttpClientBasicCredentials {
  @override
  String get _scheme => 'Basic';

  @override
  String _answer(
    String realm,
    _Challenge? challenge,
    String method,
    String target,
  ) => _of('$_user:$_password');

  static String _of(String user) => 'Basic ${base64.encode(utf8.encode(user))}';
}

/// [RFC 6750](https://www.rfc-editor.org/rfc/rfc6750)
final class _BearerCredentials(final String _token)
    extends _Credentials
    implements HttpClientBearerCredentials {
  this {
    if (!_isToken68(_token)) {
      throw ArgumentError.value(_token, 'token', 'Invalid characters');
    }
  }

  /// The `b64token` of [section 2.1](https://www.rfc-editor.org/rfc/rfc6750#section-2.1).
  /// No regular expression checks it, which every client would carry.
  static bool _isToken68(String token) {
    var end = token.length;
    while (end > 0 && token[end - 1] == '=') {
      end--;
    }
    return end > 0 &&
        token
            .substring(0, end)
            .codeUnits
            .every(
              (unit) => _isBase64(unit) || '._~-'.codeUnits.contains(unit),
            );
  }

  @override
  String get _scheme => 'Bearer';

  @override
  String _answer(
    String realm,
    _Challenge? challenge,
    String method,
    String target,
  ) => 'Bearer $_token';
}

/// [RFC 7616](https://www.rfc-editor.org/rfc/rfc7616) with MD5
final class _DigestCredentials(final String _user, final String _password)
    extends _Credentials
    implements HttpClientDigestCredentials {
  @override
  String get _scheme => 'Digest';

  static String _hash(String text) => [
    for (final byte in digests.md5(utf8.encode(text)))
      byte.toRadixString(16).padLeft(2, '0'),
  ].join();

  @override
  String? _answer(
    String realm,
    _Challenge? challenge,
    String method,
    String target,
  ) {
    if (challenge == null) return null;
    final parameters = challenge._parameters;
    final nonce = challenge._nonce!;
    final secret = _hash('$_user:$realm:$_password');
    final request = _hash('$method:$target');
    final String response;
    var quality = '';
    if (parameters['qop'] == null) {
      response = _hash('$secret:$nonce:$request');
    } else {
      final random = Random.secure();
      final own = [
        for (var i = 0; i < 2; i++)
          random.nextInt(1 << 32).toRadixString(16).padLeft(8, '0'),
      ].join();
      final count = (++challenge._uses).toRadixString(16).padLeft(8, '0');
      response = _hash('$secret:$nonce:$count:$own:auth:$request');
      quality = ', qop=auth, cnonce="$own", nc=$count';
    }
    final opaque = parameters['opaque'];
    return 'Digest username=${_quoted(_user)}, realm=${_quoted(realm)}, '
        'nonce=${_quoted(nonce)}, uri="$target", algorithm="MD5"$quality, '
        'response="$response"'
        '${opaque == null ? '' : ', opaque=${_quoted(opaque)}'}';
  }
}

/// Credentials for a server or proxy, and what it asked for last.
final class _Login(
  /// The address of a server and the start of paths, or the address of a proxy.
  final Uri _place,
  final String _realm,
  final _Credentials _credentials,
) {
  _Challenge? _challenge;

  /// Takes the place of the one of [logins] for the same, and counts on from its
  /// answers. Who answers several requests at once may add each of them.
  void _join(List<_Login> logins) {
    for (final other in logins) {
      if (other._place == _place &&
          other._realm == _realm &&
          other._credentials._scheme == _credentials._scheme) {
        _challenge = other._challenge;
        logins.remove(other);
        break;
      }
    }
    logins.add(this);
  }

  /// Answers [challenge] from now on. Its count goes on if its nonce is that of
  /// the last one, which more than one request can get.
  /// https://www.rfc-editor.org/rfc/rfc7616#section-3.4
  void _take(_Challenge challenge) {
    final last = _challenge;
    if (last != null && last._nonce == challenge._nonce) {
      challenge._uses = last._uses;
    }
    _challenge = challenge;
  }

  /// Uses the nonce that the server names in [infos] from the next request on,
  /// which saves the answer that would ask for it. If [used] is no longer the
  /// nonce, an earlier response to another request has named one already.
  /// https://www.rfc-editor.org/rfc/rfc7616#section-3.5
  void _renew(String? used, List<String>? infos) {
    final last = _challenge;
    if (last == null || infos == null || last._nonce != used) return;
    try {
      final text = 'Digest ${infos.join(',')}';
      final (_, parameters) = _ValueParser(text, ',', null, false).read();
      final nonce = parameters['nextnonce'];
      if (nonce == null || nonce == used) return;
      last._parameters['nonce'] = nonce;
      last._uses = 0;
    } on HttpException {
      // The response is good without it.
    }
  }

  bool _fits(Uri url) =>
      url.scheme == _place.scheme &&
      url.host == _place.host &&
      url.port == _place.port &&
      url.path.startsWith(_place.path);

  /// The one of [logins] that is closest to [url], and knows [scheme] and
  /// [realm] if they are given.
  static _Login? among(
    List<_Login> logins,
    Uri url, {
    String? scheme,
    String? realm,
  }) {
    _Login? best;
    for (final login in logins) {
      if (!login._fits(url) ||
          scheme != null && scheme != login._credentials._scheme ||
          realm != null && realm != login._realm) {
        continue;
      }
      if (best == null || login._place.path.length >= best._place.path.length) {
        best = login;
      }
    }
    return best;
  }
}
