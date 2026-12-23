part of 'tls.dart';

/// A digest with which a key follows from a password.
enum _Digest(
  /// Its number for CommonCrypto.
  final int _code,

  /// Its name for Windows.
  final String _name,
) {
  sha1(1, 'SHA1'),
  sha256(3, 'SHA256'),
  sha384(4, 'SHA384'),
  sha512(5, 'SHA512');

  static const names = {
    '1.2.840.113549.2.7': sha1,
    '1.2.840.113549.2.9': sha256,
    '1.2.840.113549.2.10': sha384,
    '1.2.840.113549.2.11': sha512,
  };

  /// [RFC 8018, 5.2](https://www.rfc-editor.org/rfc/rfc8018#section-5.2)
  Uint8List derive(Uint8List password, Uint8List salt, int rounds, int size) {
    final key = Bytes(size);
    (isWindows ? _deriveOnWindows : _deriveOnMacos)(
      this,
      password,
      salt,
      rounds,
      key,
    );
    return listOf(key, size) as Uint8List;
  }
}

/// A cipher of blocks, each of which depends on the one before.
enum _Cipher(
  /// Its number for CommonCrypto.
  final int _code,

  /// Its name for Windows.
  final String _name,
  final int _keySize,
) {
  aes128(0, 'AES', 16),
  aes192(0, 'AES', 24),
  aes256(0, 'AES', 32),
  des(1, 'DES', 8),
  tripleDes(2, '3DES', 24),
  weakRc2(5, 'RC2', 5);

  /// The object identifiers and the names of OpenSSL.
  static const names = {
    '2.16.840.1.101.3.4.1.2': aes128,
    '2.16.840.1.101.3.4.1.22': aes192,
    '2.16.840.1.101.3.4.1.42': aes256,
    '1.2.840.113549.3.7': tripleDes,
    'AES-128-CBC': aes128,
    'AES-192-CBC': aes192,
    'AES-256-CBC': aes256,
    'DES-CBC': des,
    'DES-EDE3-CBC': tripleDes,
  };

  /// Null if the end is not as the cipher leaves it.
  Uint8List? decrypt(Uint8List data, Uint8List key, Uint8List block) {
    final result = Bytes(data.length);
    final size = (isWindows ? _decryptOnWindows : _decryptOnMacos)(
      this,
      data,
      key,
      block,
      result,
    );
    return size == null
        ? null
        : Uint8List.sublistView(
            listOf(result, result.length) as Uint8List,
            0,
            size,
          );
  }
}
