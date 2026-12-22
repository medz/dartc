part of 'tls.dart';

/// A private key without the wrapping of PKCS #8.
final class _PrivateKey._(
  final bool isRsa,

  /// The structure of PKCS #1 or SEC 1.
  final _Der _key,
) {
  static const _rsa = '1.2.840.113549.1.1.1';
  static const _elliptic = '1.2.840.10045.2.1';

  /// Reads PKCS #8, PKCS #1 or SEC 1.
  factory(Uint8List data) {
    final der = _Der(data);
    if (der[1].tag == _Der.sequence) {
      // The version, the algorithm and the key.
      final algorithm = der[1][0].name;
      if (algorithm != _rsa && algorithm != _elliptic) {
        throw const TlsFailure('Unknown kind of private key');
      }
      return ._(algorithm == _rsa, _Der(der[2].contents));
    }
    return ._(der[1].tag == _Der.integer, der);
  }

  Uint8List get _data => _key.whole;

  /// The number of a key for an elliptic curve.
  Uint8List get _secret => _key[1].contents;
}

/// How a key is encrypted with a password.
final class const _KeyCipher(
  final Uint8List encrypted,

  /// Derives the key and the first block of a cipher with these sizes.
  final (Uint8List, Uint8List) Function(int keySize) _derive,
  final _Cipher _cipher,
) {
  /// PKCS #8 with the second scheme of PKCS #5, or null if it has another one.
  /// [RFC 8018, 6.2](https://www.rfc-editor.org/rfc/rfc8018#section-6.2)
  static _KeyCipher? ofPkcs8(Uint8List data, String password) {
    const secondScheme = '1.2.840.113549.1.5.13';
    final der = _Der(data);
    if (der[0][0].name != secondScheme) return null;
    final parameters = der[0][1];
    final derivation = parameters[0][1];
    final cipher = _Cipher.names[parameters[1][0].name];
    // The salt, the number of rounds, and maybe the size and the digest.
    final digest = derivation.parts.last;
    final code = digest.tag == _Der.sequence
        ? _digests[digest[0].name]
        : _sha1Code;
    if (cipher == null || code == null) return null;
    return _KeyCipher(
      der[1].contents,
      (size) => (
        _deriveKey(
          utf8.encode(password),
          derivation[0].contents,
          derivation[1].number,
          code,
          size,
        ),
        parameters[1][1].contents,
      ),
      cipher,
    );
  }

  /// The old way of OpenSSL, which PEM tells in its headers, or null if it is
  /// for another cipher.
  static _KeyCipher? ofPem(PemPart pem, String password) {
    final [name, digits] = pem.headers['DEK-Info']!.split(',');
    final cipher = _Cipher.names[name];
    if (cipher == null) return null;
    final block = Uint8List.fromList([
      for (var i = 0; i < digits.length; i += 2)
        int.parse(digits.substring(i, i + 2), radix: 16),
    ]);
    return _KeyCipher(pem.data, (size) {
      final secret = [...utf8.encode(password), ...block.take(8)];
      final key = <int>[];
      var last = Uint8List(0);
      while (key.length < size) {
        last = md5([...last, ...secret]);
        key.addAll(last);
      }
      return (Uint8List.fromList(key.sublist(0, size)), block);
    }, cipher);
  }

  Uint8List decrypt() {
    final (key, block) = _derive(_cipher._keySize);
    final result = _cipher.decrypt(encrypted, key, block);
    // The wrong password mostly leaves no value.
    if (result == null || result.isEmpty || result[0] != _Der.sequence) {
      throw _wrongPassword;
    }
    return result;
  }
}

const _wrongPassword = TlsFailure('The password is wrong');
