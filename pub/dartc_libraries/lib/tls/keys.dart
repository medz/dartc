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

  /// The key of [owner] in PKCS #8 with all that Windows wants to know.
  /// [RFC 5958, 2](https://www.rfc-editor.org/rfc/rfc5958#section-2)
  Uint8List _wrapped(Certificate owner) {
    const version = [_Der.integer, 1, 0];
    // [RFC 5915, 3](https://www.rfc-editor.org/rfc/rfc5915#section-3)
    final key = isRsa
        ? _data
        : _Der.write(_Der.sequence, [
            ...[_Der.integer, 1, 1],
            ..._Der.write(4, _secret),
            ..._Der.write(0xa1, _Der.write(3, [0, ...owner._publicKey])),
          ]);
    // Else Windows takes a key for a curve for one that only agrees on keys.
    const signs = [
      ...[0xa0, 0x0d, 0x30, 0x0b, 0x06, 0x03, 0x55, 0x1d, 0x0f],
      ...[0x31, 0x04, 0x03, 0x02, 0x00, 0x80],
    ];
    return _Der.write(_Der.sequence, [
      ...version,
      ...owner._keyKind.whole,
      ..._Der.write(4, key),
      if (!isRsa) ...signs,
    ]);
  }

  /// The number of a key for an elliptic curve.
  Uint8List get _secret => _key[1].contents;
}

/// How a key or certificates are encrypted with a password.
final class const _KeyCipher._(
  final Uint8List encrypted,

  /// Derives the key and the first block of a cipher with these sizes.
  final (Uint8List, Uint8List) Function(int keySize) _derive,
  final _Cipher _cipher,
) {
  /// As the [algorithm] of PKCS #5 or PKCS #12 says.
  factory(_Der algorithm, Uint8List encrypted, String password) {
    final parameters = algorithm[1];
    return switch (algorithm[0].name) {
      '1.2.840.113549.1.5.13' => ._ofScheme2(parameters, encrypted, password),
      '1.2.840.113549.1.5.3' => ._ofScheme1(
        parameters,
        encrypted,
        password,
        md5,
      ),
      '1.2.840.113549.1.5.10' => ._ofScheme1(
        parameters,
        encrypted,
        password,
        sha1,
      ),
      '1.2.840.113549.1.12.1.3' => ._ofBundle(
        parameters,
        encrypted,
        password,
        .tripleDes,
      ),
      '1.2.840.113549.1.12.1.6' => ._ofBundle(
        parameters,
        encrypted,
        password,
        .weakRc2,
      ),
      _ => throw _unknown,
    };
  }

  static const _unknown = TlsFailure(
    'The key or certificate is encrypted with an unknown cipher',
  );

  /// [RFC 8018, 6.2](https://www.rfc-editor.org/rfc/rfc8018#section-6.2)
  factory _ofScheme2(_Der parameters, Uint8List encrypted, String password) {
    final derivation = parameters[0][1];
    final cipher = _Cipher.names[parameters[1][0].name];
    // The salt, the number of rounds, and maybe the size and the digest.
    final last = derivation.parts.last;
    final digest = last.tag == _Der.sequence
        ? _Digest.names[last[0].name]
        : _Digest.sha1;
    if (cipher == null || digest == null) throw _unknown;
    return _KeyCipher._(
      encrypted,
      (size) => (
        digest.derive(
          utf8.encode(password),
          derivation[0].octets,
          derivation[1].number,
          size,
        ),
        parameters[1][1].octets,
      ),
      cipher,
    );
  }

  /// [RFC 8018, 6.1](https://www.rfc-editor.org/rfc/rfc8018#section-6.1)
  factory _ofScheme1(
    _Der parameters,
    Uint8List encrypted,
    String password,
    Uint8List Function(List<int> data) digest,
  ) => _KeyCipher._(encrypted, (size) {
    var key = digest([...utf8.encode(password), ...parameters[0].octets]);
    for (var i = 1; i < parameters[1].number; i++) {
      key = digest(key);
    }
    return (
      Uint8List.sublistView(key, 0, size),
      Uint8List.sublistView(key, size, 16),
    );
  }, .des);

  /// The ciphers of old files of PKCS #12.
  factory _ofBundle(
    _Der parameters,
    Uint8List encrypted,
    String password,
    _Cipher cipher,
  ) {
    Uint8List derive(int purpose, int size) => _deriveForBundle(
      purpose,
      password,
      parameters[0].octets,
      parameters[1].number,
      size,
    );
    const forKey = 1;
    const forBlock = 2;
    return _KeyCipher._(
      encrypted,
      (size) => (derive(forKey, size), derive(forBlock, 8)),
      cipher,
    );
  }

  /// The old way of OpenSSL, which PEM tells in its headers.
  factory ofPem(PemPart pem, String password) {
    final [name, digits] = pem.headers['DEK-Info']!.split(',');
    final cipher = _Cipher.names[name] ?? (throw _unknown);
    final block = Uint8List.fromList([
      for (var i = 0; i < digits.length; i += 2)
        int.parse(digits.substring(i, i + 2), radix: 16),
    ]);
    return _KeyCipher._(pem.data, (size) {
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

/// [RFC 7292, B.2](https://www.rfc-editor.org/rfc/rfc7292#appendix-B.2) with
/// SHA-1.
Uint8List _deriveForBundle(
  int purpose,
  String password,
  Uint8List salt,
  int rounds,
  int size,
) {
  const block = 64;
  List<int> repeated(List<int> bytes) => [
    for (var i = 0; i < (bytes.length + block - 1) ~/ block * block; i++)
      bytes[i % bytes.length],
  ];
  final input = [
    ...repeated(salt),
    ...repeated([
      for (final unit in [...password.codeUnits, 0]) ...[unit >> 8, unit & 255],
    ]),
  ];
  final key = <int>[];
  while (true) {
    var last = sha1([...List.filled(block, purpose), ...input]);
    for (var i = 1; i < rounds; i++) {
      last = sha1(last);
    }
    key.addAll(last);
    if (key.length >= size) return Uint8List.fromList(key.sublist(0, size));
    // Each block of the input grows by the result and one.
    for (var start = 0; start < input.length; start += block) {
      var carry = 1;
      for (var i = block - 1; i >= 0; i--) {
        carry += input[start + i] + last[i % last.length];
        input[start + i] = carry & 255;
        carry >>= 8;
      }
    }
  }
}

const _wrongPassword = TlsFailure('The password is wrong');

/// A library that leaves files with keys and certificates to this one, because
/// it would keep what it reads, or knows fewer ciphers.
abstract base class _OwnFormats() extends TlsLibrary {
  @override
  Uint8List decryptKey(PemPart pem, String password) {
    if (pem.headers.isNotEmpty) {
      return _KeyCipher.ofPem(pem, password).decrypt();
    }
    return _decryptKey(_Der(pem.data), password);
  }

  /// PKCS #8 with a password.
  static Uint8List _decryptKey(_Der der, String password) =>
      _KeyCipher(der[0], der[1].octets, password).decrypt();

  /// [RFC 7292, 4](https://www.rfc-editor.org/rfc/rfc7292#section-4)
  @override
  (List<Uint8List>, Uint8List?) readBundle(Uint8List data, String password) {
    const encryptedData = '1.2.840.113549.1.7.6';
    const keyBag = '1.2.840.113549.1.12.10.1.1';
    const encryptedKeyBag = '1.2.840.113549.1.12.10.1.2';
    const certificateBag = '1.2.840.113549.1.12.10.1.3';
    final certificates = <Uint8List>[];
    Uint8List? key;
    // The version comes first.
    for (final part in _Der(_Der(data)[1][1][0].octets).parts) {
      final content = part[1][0];
      final _Der bags;
      if (part[0].name == encryptedData) {
        final inner = content[1];
        bags = _Der(_KeyCipher(inner[1], inner[2].octets, password).decrypt());
      } else {
        bags = _Der(content.octets);
      }
      for (final bag in bags.parts) {
        final value = bag[1][0];
        switch (bag[0].name) {
          case keyBag:
            key = value.whole;
          case encryptedKeyBag:
            key = _decryptKey(value, password);
          case certificateBag:
            certificates.add(value[1][0].octets);
        }
      }
    }
    return (certificates, key);
  }
}
